package Developer::Dashboard::Web::App;

use strict;
use warnings;

our $VERSION = '6.59';

use Capture::Tiny qw(capture);
use Digest::SHA qw(sha256_hex);
use Encode qw(decode encode FB_CROAK LEAVE_SRC);
use Errno qw(EACCES ENOENT ENOTDIR EPERM);
use File::Basename qw(dirname);
use File::ShareDir qw(dist_dir);
use POSIX qw(strftime);
use File::Spec;
use Scalar::Util qw(blessed);
use URI;
use URI::Escape qw(uri_escape uri_unescape);
use Cwd qw(abs_path);
use Time::HiRes ();
use bytes ();
use Developer::Dashboard::PathIdentity qw(current_working_directory _same_or_descendant_path _ancestor_walk_at_bound _ancestor_walk_examinable);
use Developer::Dashboard::PathRegistry ();

use Developer::Dashboard::JSON qw(json_encode json_encode_with_options json_encode_stored json_decode_stored);
use Developer::Dashboard::Platform qw(command_in_path is_windows);
use Developer::Dashboard::TextUtils qw(_trim);
use Developer::Dashboard::HtmlEscape qw(_escape_html _escape_html_attr);
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::Codec qw(decode_payload strip_editor_markers separate_editor_markers strip_transient_query page_request_mode);
use Developer::Dashboard::Zipper ();
use Developer::Dashboard::SkillDispatcher ();
use Developer::Dashboard::Auth ();
use Developer::Dashboard::Web::Source qw(source_authority effective_authority_port);
our $MODULE_SOURCE_PATH = File::Spec->rel2abs(__FILE__);
our $ORIG_CWD = current_working_directory();    # compile-time CWD so rel2abs resolves correctly even after chdir
our $MACHINE_IP_CACHE_TTL_SECONDS = 5;

# new(%args)
# Constructs the browser-facing dashboard web application.
# Input: auth, pages, sessions, config, and optional actions/resolver objects.
# Output: Developer::Dashboard::Web::App object.
sub new {
    my ( $class, %args ) = @_;
    my $auth     = $args{auth}     || die 'Missing auth store';
    my $pages    = $args{pages}    || die 'Missing page store';
    my $sessions = $args{sessions} || die 'Missing session store';
    my $runtime = $args{runtime};
    if ( !$runtime ) {
        $runtime = Developer::Dashboard::PageRuntime->new(
            paths => ref($pages) eq 'Developer::Dashboard::PageStore' ? $pages->{paths} : undef,
        );
    }
    return bless {
        actions  => $args{actions},
        auth     => $auth,
        config   => $args{config},
        pages    => $pages,
        prompt   => $args{prompt},
        runtime  => $runtime,
        resolver => $args{resolver},
        sessions => $sessions,
    }, $class;
}

# DESTROY()
# Closes the web app's optional saved-nav filesystem watcher during teardown.
# Input: app object supplied by Perl destruction.
# Output: no value; close failures are emitted as visible warnings.
sub DESTROY {
    my ($self) = @_;
    my $watcher = $self->{_saved_nav_items_watcher};
    return if !ref($watcher) || !$watcher->can('close');
    return if $watcher->close;
    my $error = $watcher->can('last_error') ? $watcher->last_error : undef;
    warn "Saved nav snapshot watcher close failed: "
      . ( defined $error && $error ne '' ? $error : 'unknown close failure' ) . "\n";
    return;
}

# HTTP methods that can change server state. The Origin/Referer half of the
# cross-site request forgery defense applies to exactly these, because a
# browser only guarantees an Origin header on a cross-site state-changing
# request. The fetch-metadata half below carries no such limit and covers GET
# too, which is what the code-executing saved-Ajax route needs.
my %STATE_CHANGING_METHODS = map { $_ => 1 } qw(POST PUT DELETE PATCH);

# Fetch-metadata values that mean the request was not issued by this
# dashboard's own pages. The browser sets Sec-Fetch-Site itself and it is a
# forbidden header name, so page script can neither forge nor suppress it.
# `same-origin` is the dashboard's own page and `none` is a user-initiated load
# (typed URL, bookmark, browser start-up), so both stay outside the check.
my %FOREIGN_FETCH_SITES = map { $_ => 1 } qw(cross-site same-site);

# _csrf_rejection_response(%args)
# Cross-site request forgery choke point for every request. Browsers
# unconditionally attach an Origin header to cross-site state-changing
# requests (and legacy flows carry a Referer), so a foreign Origin/Referer
# identifies an attack regardless of trust tier: the loopback-admin shortcut,
# an ambient helper session cookie, and even valid machine credentials must all
# refuse to act on it. Requests carrying neither header are allowed because
# non-browser machine clients (curl, registered x-dd-api-key consumers) send
# neither, while a hostile page cannot suppress the Origin header on a
# cross-site state-changing request. A GET needs the separate fetch-metadata
# check, which runs first and on every method.
# Input: normalized request method and headers (host, origin, referer,
# sec-fetch-site).
# Output: 403 empty-body response array reference when the browser context is
# foreign, otherwise undef and the request proceeds to tier dispatch.
sub _csrf_rejection_response {
    my ( $self, %args ) = @_;

    # Fetch metadata is checked on every method, not just the state-changing
    # ones: a saved-Ajax handler is an operator-written script that the
    # `/ajax/<file>` route runs from a plain GET, so GET is not a safe method
    # here. Origin cannot defend that route — browsers omit Origin on
    # same-origin GETs, and a hostile page can drop its Referer with a referrer
    # policy — but it cannot touch Sec-Fetch-Site.
    return $self->_csrf_forbidden_response if $self->_fetch_site_is_foreign(%args);

    my $method = uc( $args{method} || 'GET' );
    return undef if !$STATE_CHANGING_METHODS{$method};
    my $headers = $args{headers} || {};
    my $source = _browser_source_value($headers);
    return undef if $source eq '';
    return $self->_csrf_forbidden_response
      if !$self->_request_source_is_same_site( source => $source, headers => $headers );
    return undef;
}

# _fetch_site_is_foreign(%args)
# Reports whether the browser itself labelled this request as coming from
# another site. A request carrying no Sec-Fetch-Site is never foreign, which
# keeps non-browser clients (curl, registered x-dd-api-key consumers) and
# browsers too old to send fetch metadata working exactly as before; a hostile
# page cannot reach that shape, because every browser that can be scripted into
# making the request also sends the header. A cross-site or same-site label is
# foreign unless the accompanying Origin/Referer names this dashboard or a
# trusted local alias, which keeps the localhost/127.0.0.1 pair — one host to
# the loopback trust model, two sites to the browser — serving normally.
# Input: normalized request headers (sec-fetch-site, origin, referer, host).
# Output: boolean true when the request comes from a foreign browser context.
sub _fetch_site_is_foreign {
    my ( $self, %args ) = @_;
    my $headers = $args{headers} || {};
    my $raw_site = $headers->{'sec-fetch-site'};
    return 0 if !defined $raw_site || ref($raw_site);
    return 0 if $raw_site eq 'same-origin' || $raw_site eq 'none';
    my $site = lc $raw_site;
    $site =~ s/^\s+//;
    $site =~ s/\s+$//;
    return 0 if !$FOREIGN_FETCH_SITES{$site};
    my $source = _browser_source_value($headers);
    return 1 if $source eq '';
    return $self->_request_source_is_same_site( source => $source, headers => $headers ) ? 0 : 1;
}

# _browser_source_value($headers)
# Picks the header that names the browser context a request came from. Origin
# wins when present and Referer is the legacy fallback; reference-valued header
# values (a shape no HTTP stack produces) count as absent so the caller never
# dereferences one.
# Input: normalized request headers hash reference.
# Output: raw source header string, empty when the request carries neither.
sub _browser_source_value {
    my ($headers) = @_;
    my $origin = defined $headers->{origin} && !ref( $headers->{origin} ) ? $headers->{origin} : '';
    return $origin if $origin ne '';
    return defined $headers->{referer} && !ref( $headers->{referer} ) ? $headers->{referer} : '';
}

# _request_source_is_same_site(%args)
# Decides whether one Origin or Referer value names this dashboard itself.
# The serialized authority (host[:port]) must equal the request's own Host
# header whole, or the source host must be a trusted local alias - a numeric
# loopback literal, the localhost family, or a configured
# web.ssl_subject_alt_names entry - on the Host's effective port (issue 630).
# The name semantics mirror the loopback-admin trust check, but a name alone
# is never this dashboard: another service on another localhost port is a
# foreign origin that happens to share a trusted name, and it must neither
# autosave CODE nor execute a saved handler. An absent source port is the
# source scheme's default (http 80, https 443), never any port, and an absent
# Host port is that same default, because a browser omits a port only when it
# is the default for the scheme it used. Scheme is not judged past its
# default port, so the SSL front-proxy shape - an https page, the serving port
# in Host, TLS bytes forwarded unmodified - stands. No Host at all keeps the
# alias answer: a browser request always carries Host, and a client that can
# omit Host can omit Origin too, which is the accepted headerless shape, not
# this hole. An opaque "null" origin (sandboxed frame, data: URL) never
# matches.
# Input: source header value (Origin value or full Referer URL) plus the
# normalized request headers.
# Output: boolean true when the source is this dashboard's own origin.
sub _request_source_is_same_site {
    my ( $self, %args ) = @_;
    my $authority = source_authority( $args{source} );
    return 0 if !defined $authority;
    my $headers = $args{headers} || {};
    my $request_host = defined $headers->{host} && !ref( $headers->{host} ) ? lc $headers->{host} : '';
    $request_host =~ s/^\s+//;
    $request_host =~ s/\s+$//;
    return 1 if $request_host ne '' && lc($authority) eq $request_host;
    my $config_has_web_settings = blessed( $self->{config} ) && $self->{config}->can('web_settings');
    return 0 if !$self->{auth}->host_is_local_alias(
        host                 => $authority,
        extra_loopback_hosts => (
            $config_has_web_settings
            ? ( $self->_web_settings->{ssl_subject_alt_names} || [] )
            : []
        ),
    );
    return 1 if $request_host eq '';
    my ($scheme) = ( $args{source} // '' ) =~ /\A\s*([A-Za-z][A-Za-z0-9+.-]*):\/\//s;
    my %default_port = ( http => 80, ws => 80, https => 443, wss => 443 );
    my $default = $default_port{ lc( $scheme // '' ) };
    my $source_port = effective_authority_port( $authority, $default );
    my $host_port   = effective_authority_port( $request_host, $default );
    return defined $source_port && defined $host_port && $source_port == $host_port ? 1 : 0;
}

# _source_authority($value)
# Extracts the host[:port] authority from one Origin or Referer header value.
# Origin is a serialized origin (scheme://host[:port]); Referer is a full URL,
# so everything from the first path/query/fragment delimiter is dropped. The
# opaque "null" origin and values that do not parse as a single clean
# authority (embedded userinfo or whitespace only appear in crafted headers —
# browsers serialize neither) are reported as unparsable, which callers treat
# as foreign.
# Input: raw header string.
# Output: authority string, or undef when the value is opaque or unparsable.
sub _source_authority {
    my ($value) = @_;
    return source_authority($value);
}

# _csrf_forbidden_response()
# Builds the denial for a state-changing request arriving from a foreign
# browser context. The body stays empty so a cross-site attacker page learns
# nothing about the dashboard from the refusal.
# Input: none.
# Output: response array reference with a 403 empty plain-text body.
sub _csrf_forbidden_response {
    return [
        403,
        'text/plain; charset=utf-8',
        '',
    ];
}


# _accept_parts($text, $separator)
# Issue 740: split one Accept list on a separator that stands
# outside any quoted string, honouring quoted-pair escapes, so
# a comma or semicolon inside a parameter value is data and
# never a new entry or parameter. A quote left open keeps the
# rest whole and is named, never guessed closed.
# Input: text, one separator character.
# Output: list of [part, unclosed-quote boolean].
sub _accept_parts {
    my ( $text, $separator ) = @_;
    my @parts;
    my $part   = '';
    my $quoted = 0;
    my @chars  = split //, $text;
    while (@chars) {
        my $char = shift @chars;
        if ( $quoted && $char eq '\\' && @chars ) { $part .= $char . shift @chars; next }
        if ( $char eq '"' ) { $quoted = !$quoted; $part .= $char; next }
        if ( !$quoted && $char eq $separator ) { push @parts, [ $part, 0 ]; $part = ''; next }
        $part .= $char;
    }
    push @parts, [ $part, $quoted ? 1 : 0 ];
    return @parts;
}

# _browser_navigation()
# Issue 740: a browser navigation is a GET whose Accept
# explicitly lists text/html with a non-zero quality. The
# request judged is the outermost one that arrived, so an
# internal bookmark forward re-dispatched as GET never shells
# an outer POST or HEAD. Every text/html entry and every q
# parameter on it, name case-insensitive, is judged whole:
# any q=0, malformed quality or unclosed quote anywhere on
# text/html is doubt, and doubt, no Accept, wildcards and
# every other method keep the standing body byte for byte, so
# no machine client is ever reshelled on a guess. A fault on
# another media type says nothing about text/html.
# Input: none. Output: boolean.
sub _browser_navigation {
    my ($self) = @_;
    my $request = $self->{_error_shell_request} || return 0;
    return 0 if uc( $request->{method} || 'GET' ) ne 'GET';
    my $accept = ( $request->{headers} || {} )->{accept};
    return 0 if !defined $accept || ref $accept;
    my $html = 0;
    for my $entry ( _accept_parts( $accept, ',' ) ) {
        my @parts = _accept_parts( $entry->[0], ';' );
        my $media = lc( _trim( ( shift @parts )->[0] // '' ) );
        next if $media ne 'text/html';
        return 0 if $entry->[1];
        $html = 1;
        for my $param (@parts) {
            if ( $param->[0] !~ /\A\s*([^=\s]+)\s*=\s*(.*?)\s*\z/s ) {
                return 0 if $param->[0] =~ /\A\s*q(?:\s|\z)/i;
                next;
            }
            my ( $name, $value ) = ( $1, $2 );
            next if lc($name) ne 'q';
            return 0
              if $value !~ /\A(?:0(?:\.\d{0,3})?|1(?:\.0{0,3})?)\z/
              || $value + 0 == 0;
        }
    }
    return $html;
}

# _error_shell_response($status, $heading, $sentence)
# Issue 740: the one approved error shell, built only at the
# in-scope seats for a browser navigation. Heading and
# sentence arrive fixed by the seat (the 404 path already
# percent-encoded once), so no query, token, cookie or
# filesystem path can ride into it. No script, no external
# asset. The style is Ada's pass-39 mock exact, browser
# h1 and p defaults and all, plus the one prescribed
# focus-visible outline: no phone media, no overflow-wrap
# and no silent design improvement, so the built page is
# the approved page (Ada FAIL and Ryan rulings, 20 Dec 2026).
# Input: status, exact heading, exact sentence.
# Output: HTML response array reference at that status.
sub _error_shell_response {
    my ( $status, $heading, $sentence ) = @_;
    for my $text ( $heading, $sentence ) {
        $text =~ s/&/&amp;/g;
        $text =~ s/</&lt;/g;
        $text =~ s/>/&gt;/g;
    }
    return [ $status, 'text/html; charset=utf-8', <<"HTML" ];
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>Developer Dashboard</title>
  <style>
    body { font-family: -apple-system, "Segoe UI", Roboto, sans-serif; background: #f7f9fb; margin: 0; color: #1c2733; }
    header { background: #16212e; color: #ffffff; padding: 16px 20px; font-weight: 700; }
    main { max-width: 460px; margin: 60px auto; background: #ffffff; border: 1px solid #d5dde5; border-radius: 12px; padding: 24px; }
    a.btn { display: inline-block; margin-top: 14px; background: #2273c2; color: #ffffff; text-decoration: none; border-radius: 8px; padding: 11px 18px; font-weight: 600; }
    a.btn:focus-visible { outline: 3px solid #16212e; outline-offset: 2px; }
  </style>
</head>
<body>
  <header>Developer Dashboard</header>
  <main>
    <h1>$heading</h1>
    <p>$sentence</p>
    <a class="btn" href="/">Go to the dashboard</a>
  </main>
</body>
</html>
HTML
}

# _not_found_shell_or_standing($self, $path)
# Issue 740: the in-scope 404 seats alone. The shown address
# is the path only, percent-encoded once segment by segment,
# so hostile markup, spaces, quotes and non-ASCII never
# reflect raw and a literal percent is never decoded again.
# Input: request path. Output: shell or standing plain 404.
sub _not_found_shell_or_standing {
    my ( $self, $path ) = @_;
    return [ 404, 'text/plain; charset=utf-8', "Not found\n" ]
      if !$self->_browser_navigation;
    my $shown = join '/', map { uri_escape($_) } split m{/}, _utf8_bytes( $path // '/' ), -1;
    return _error_shell_response( 404, 'This page does not exist',
        "Nothing is saved at $shown. Check the address, or go to the dashboard." );
}

# _transient_url_tokens_allowed()
# Reports whether tokenized transient web execution is enabled by environment.
# Input: none.
# Output: boolean true when DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS enables transient web tokens.
sub _transient_url_tokens_allowed {
    return defined $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS}
      && $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} =~ /\A(?:1|true|yes|on)\z/i;
}

# _transient_url_forbidden_response()
# Builds the default-deny response for tokenized transient web execution.
# Input: none.
# Output: response array reference with a 403 plain-text error.
sub _transient_url_forbidden_response {
    return [
        403,
        'text/plain; charset=utf-8',
        "Transient token URLs are disabled. Save the page as a bookmark file or set DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS=1.\n",
    ];
}

# _transient_code_token_response()
# Refuses caller-supplied tokens that carry executable page or Ajax code.
# Input: none.
# Output: response array reference with a 403 plain-text refusal.
sub _transient_code_token_response {
    return [
        403,
        'text/plain; charset=utf-8',
        "Caller-supplied CODE tokens are disabled. Save the page or handler before running it.\n",
    ];
}

# _editor_disabled()
# Reports whether the web service is running in read-only no-editor mode.
# Input: none.
# Output: boolean true when bookmark editing and source views are disabled.
sub _editor_disabled {
    my ($self) = @_;
    return 0 if !blessed( $self->{config} ) || !$self->{config}->can('web_settings');
    my $session = $self->_session_web_record;
    return $session->{no_editor} ? 1 : 0 if $session && defined $session->{no_editor};
    my $settings = $self->_web_settings;
    return $settings->{no_editor} ? 1 : 0;
}

# _session_web_record()
# Issue 862: this serve session's own web record, read from the
# state root the serving process runs under. The record carries
# the session's editor and indicators values, which the serve was
# started with and which were never saved into the standing
# config; for those two keys the record reads ahead of the
# config. Only a serving process reads it - the web service
# marker is set by the serve's own start paths - so an
# application built outside a serve sees no record at all.
# Input: none.
# Output: web record hash reference, or undef when this process
# is not a serve, the record is absent, or it cannot be read.
sub _session_web_record {
    my ($self) = @_;
    return $self->{_session_web_record} if exists $self->{_session_web_record};
    $self->{_session_web_record} = undef;
    return undef if !$ENV{DEVELOPER_DASHBOARD_WEB_SERVICE};
    my $config = $self->{config};
    return undef if !blessed($config) || !blessed( $config->{paths} )
      || !$config->{paths}->can('state_root');
    my $file = File::Spec->catfile( $config->{paths}->state_root, 'web.json' );
    return undef if !-f $file;
    my $record = eval {
        open my $fh, '<:raw', $file or die "Unable to read $file: $!\n";
        local $/;
        my $raw = <$fh>;
        close $fh;
        defined $raw && $raw ne '' ? json_decode_stored($raw) : undef;
    };
    $self->{_session_web_record} = ref($record) eq 'HASH' ? $record : undef;
    return $self->{_session_web_record};
}

# _indicators_disabled()
# Reports whether the web service is running with the top-right browser chrome hidden.
# Input: none.
# Output: boolean true when the right-top browser indicators/context area is disabled.
sub _indicators_disabled {
    my ($self) = @_;
    return 0 if !blessed( $self->{config} ) || !$self->{config}->can('web_settings');
    my $session = $self->_session_web_record;
    return $session->{no_indicators} ? 1 : 0 if $session && defined $session->{no_indicators};
    my $settings = $self->_web_settings;
    return $settings->{no_indicators} ? 1 : 0;
}

# _web_settings()
# Returns the web settings snapshot for this request, resolving it lazily once
# so authorization and page chrome share the same layered configuration read.
# Direct callers outside handle() continue to receive a fresh config lookup.
# Input: none.
# Output: web settings hash reference, or an empty hash when unavailable.
sub _web_settings {
    my ($self) = @_;
    my $config = $self->{config};
    return {} if !blessed($config) || !$config->can('web_settings');
    return $self->{_request_web_settings} if exists $self->{_request_web_settings}
      && defined $self->{_request_web_settings};
    my $snapshot = $self->_request_config_snapshot;
    my $settings = $snapshot
      ? $config->web_settings( merged_config => $snapshot->{merged_config} )
      : $config->web_settings;
    $self->{_request_web_settings} = $settings if exists $self->{_request_web_settings};
    return $settings;
}

# _request_config_snapshot()
# Lazily reads merged runtime configuration once within handle(), reusing an
# application snapshot only while its watched configuration roots, high-resolution
# config-file metadata, native watcher state, and relevant environment selectors
# remain unchanged. The request-local copy retains skill
# entries and the lazily normalized indicator collector projection; direct calls
# outside a request do not use the request cache.
# Input: none.
# Output: hash reference containing merged_config and skill_config_entries, or
# undef when outside a request or the config object cannot provide merged data.
sub _request_config_snapshot {
    my ($self) = @_;
    return undef if !exists $self->{_request_config_snapshot};
    return $self->{_request_config_snapshot} if defined $self->{_request_config_snapshot};
    my $config = $self->{config};
    return undef if !blessed($config) || !$config->can('merged');

    my $watcher = $self->_config_snapshot_watcher;
    my $environment_signature = $self->_config_snapshot_environment_signature;
    my $cached = $self->{_config_snapshot_cache};
    my $portable_signature;
    my @skill_entries;
    my $watch_paths;
    $watch_paths = $self->_config_snapshot_watch_paths( \@skill_entries );
    $portable_signature = $self->_config_snapshot_portable_signature( $watch_paths, \@skill_entries );
    if ( !$watcher ) {
        if ( ref($cached) eq 'HASH' ) {
            if ( defined $cached->{environment_signature} ) {
                if ( $cached->{environment_signature} eq $environment_signature ) {
                    if ( defined $cached->{portable_signature} ) {
                        if ( $cached->{portable_signature} eq $portable_signature ) {
                            $self->{_request_config_snapshot} = $cached->{snapshot};
                            return $cached->{snapshot};
                        }
                    }
                }
            }
        }
    }
    if ( $watcher
        && ref($cached) eq 'HASH'
        && defined $cached->{environment_signature}
        && $cached->{environment_signature} eq $environment_signature
        && defined $cached->{watch_signature}
        && defined $cached->{portable_signature}
        && $cached->{portable_signature} eq $portable_signature )
    {
        # Keep the watcher result as a separate decision after the cache
        # signatures have matched; this makes the event-backed reuse check
        # explicit and independently testable for both outcomes.
        my $watcher_unchanged = $watcher->unchanged( $cached->{watch_signature} );
        if ($watcher_unchanged) {
            $self->{_request_config_snapshot} = $cached->{snapshot};
            return $cached->{snapshot};
        }
        else {
            # A native change makes this application snapshot stale. Drop it
            # before rebuilding so a failed refresh cannot leave stale data.
            delete $self->{_config_snapshot_cache};
        }
    }

    my $watch_signature;
    my $watch_ready = 0;
    if ($watcher) {
        $watch_signature = json_encode(
            {
                environment => $environment_signature,
                paths       => $watch_paths,
            }
        );
        $watch_ready = $watcher->configure( $watch_signature, $watch_paths ) ? 1 : 0;
        if ( !$watch_ready ) {
            my $reason = $watcher->can('last_error') ? $watcher->last_error : undef;
            $reason = 'watch backend rejected the configuration inventory'
              if !defined $reason || $reason eq '';
            warn "Config snapshot watch disabled: $reason\n";
            $self->{_config_snapshot_watcher_unavailable} = 1;
            delete $self->{_config_snapshot_watcher};
            delete $self->{_config_snapshot_cache};
            $watcher = undef;
            $portable_signature = $self->_config_snapshot_portable_signature( $watch_paths, \@skill_entries );
        }
    }

    my @skill_config_entries;
    my $merged_config = $config->merged( skill_config_entries_out => \@skill_config_entries );
    my $snapshot = {
        merged_config        => $merged_config,
        skill_config_entries => \@skill_config_entries,
    };
    $self->{_request_config_snapshot} = $snapshot;

    if ($watch_ready) {
        my @fresh_skill_entries;
        my $fresh_paths = $self->_config_snapshot_watch_paths( \@fresh_skill_entries );
        my $fresh_portable_signature = $self->_config_snapshot_portable_signature( $fresh_paths, \@fresh_skill_entries );
        if ( join( "\0", @{$fresh_paths} ) eq join( "\0", @{$watch_paths} )
            && defined $portable_signature
            && $fresh_portable_signature eq $portable_signature
            && $watcher->unchanged($watch_signature) )
        {
            $self->{_config_snapshot_cache} = {
                environment_signature => $environment_signature,
                watch_signature       => $watch_signature,
                portable_signature    => $portable_signature,
                snapshot              => $snapshot,
            };
        }
        else {
            delete $self->{_config_snapshot_cache};
        }
    }
    else {
        my @fresh_skill_entries;
        my $fresh_paths = $self->_config_snapshot_watch_paths( \@fresh_skill_entries );
        my $fresh_signature = $self->_config_snapshot_portable_signature( $fresh_paths, \@fresh_skill_entries );
        if ( defined $portable_signature && $fresh_signature eq $portable_signature ) {
            $self->{_config_snapshot_cache} = {
                environment_signature => $environment_signature,
                portable_signature    => $portable_signature,
                snapshot              => $snapshot,
            };
        }
        else {
            delete $self->{_config_snapshot_cache};
        }
    }

    return $snapshot;
}

# _config_snapshot_portable_signature($watch_paths, $skill_entries)
# Builds a cross-platform freshness signature for configuration snapshots.
# Directory metadata catches layer and skill additions/removals, and SHA-256
# of every exact config input catches same-size in-place and utime-disguised
# edits regardless of timestamp resolution, on every road: portable, native
# watcher, and the watcher-rejected fallback. ctime (stat field 10) is
# deliberately not signed. A just-closed file's ctime can refine forward by
# sub-millisecond steps with no write (issue 761), so signing it rebuilt
# unchanged snapshots; no bucket, tolerance or settle sleep can tell that
# refinement from a disguised edit inside the same window, which is exactly
# what the content digest decides. Device, inode, mode, size and mtime still
# sign every directory and file, and a native watcher event still
# invalidates in _request_config_snapshot().
# Input: array reference of existing directories returned by
# _config_snapshot_watch_paths(), and optional array reference of installed
# skill entries captured during that same discovery pass.
# Output: deterministic SHA-256 signature string; filesystem read failures die
#         visibly rather than allowing stale configuration to be reused.
sub _config_snapshot_portable_signature {
    my ( $self, $watch_paths, $skill_entries ) = @_;
    die "Config snapshot watch paths must be an array reference\n"
      if ref($watch_paths) ne 'ARRAY';
    die "Config snapshot skill entries must be an array reference\n"
      if defined $skill_entries && ref($skill_entries) ne 'ARRAY';
    my $config = $self->{config};
    my @files;
    if ( blessed($config) && $config->can('_global_config_files') ) {
        push @files, $config->_global_config_files;
    }
    my $paths = blessed($config) ? $config->{paths} : undef;
    if ( defined $skill_entries ) {
        for my $skill ( @{$skill_entries} ) {
            next if ref($skill) ne 'HASH' || ref( $skill->{layers} ) ne 'ARRAY';
            push @files, map {
                File::Spec->catfile( $_, 'config', 'config.json' )
            } @{ $skill->{layers} };
        }
    }
    elsif ( blessed($paths) && $paths->can('installed_skill_entries') ) {
        for my $skill ( $paths->installed_skill_entries( include_disabled => 1 ) ) {
            next if ref($skill) ne 'HASH' || ref( $skill->{layers} ) ne 'ARRAY';
            push @files, map {
                File::Spec->catfile( $_, 'config', 'config.json' )
            } @{ $skill->{layers} };
        }
    }
    if ( blessed($paths) && $paths->can('nested_skill_entries') ) {

        # Nested skill config is merged at every depth: Config
        # _skill_config_entries() walks this same recursive enumerator and
        # skips only the top-level (fewer than two segments) entries, which
        # the installed layers above already sign. Mirror that selection
        # exactly, disabled nested skills included in neither, so every
        # config/config.json the merge can read is digested here however
        # deep it stands. Their watched directories do not move on an
        # in-place edit, so without this a nested edit, plain or disguised,
        # served the old snapshot until a native event (issue 761). A
        # depth cap or a one-level skills scan would leave deeper skills
        # stale in the same way.
        for my $nested ( $paths->nested_skill_entries ) {
            next if ref($nested) ne 'HASH' || ref( $nested->{segments} ) ne 'ARRAY';
            next if @{ $nested->{segments} } < 2;
            next if !defined $nested->{dir} || ref( $nested->{dir} ) || $nested->{dir} eq '';
            push @files, File::Spec->catfile( $nested->{dir}, 'config', 'config.json' );
        }
    }
    if ( blessed($paths) && $paths->can('current_project_root') ) {
        my $project = $config->{repo_root} || $paths->current_project_root;
        push @files, File::Spec->catfile( $project, '.developer-dashboard.json' )
          if defined $project && $project ne '';
    }

    my @inventory;
    for my $directory ( sort @$watch_paths ) {
        my @link_stat = $self->_config_snapshot_lstat($directory);
        die "Unable to inspect config snapshot directory '$directory': $!\n" if !@link_stat;
        my @stat = $self->_config_snapshot_stat($directory);
        die "Unable to inspect config snapshot directory '$directory': $!\n" if !@stat;
        push @inventory,
          [ 'directory', $directory, @link_stat[ 0, 1, 2, 7, 9 ], @stat[ 0, 1, 2, 7, 9 ] ];
    }
    my %seen;
    for my $file ( sort grep { defined $_ && !ref($_) && $_ ne '' && !$seen{$_}++ } @files ) {
        my @link_stat = $self->_config_snapshot_lstat($file);
        if ( !@link_stat ) {
            next if $! == ENOENT || $! == ENOTDIR;
            die "Unable to inspect config snapshot file '$file': $!\n";
        }
        my @stat = $self->_config_snapshot_stat($file);
        die "Unable to inspect config snapshot file '$file': $!\n" if !@stat;
        my $digest;
        if ( -f $file ) {
            my $fh = $self->_config_snapshot_open($file);
            die "Unable to read config snapshot file '$file': $!\n" if !$fh;
            my $sha = Digest::SHA->new(256);
            $sha->addfile($fh);
            $self->_config_snapshot_close($fh)
              or die "Unable to close config snapshot file '$file': $!\n";
            $digest = $sha->hexdigest;
        }
        push @inventory,
          [ 'file', $file, @link_stat[ 0, 1, 2, 7, 9 ], @stat[ 0, 1, 2, 7, 9 ], $digest ];
    }
    return sha256_hex( json_encode(\@inventory) );
}

# _config_snapshot_lstat($path)
# Reads link metadata for a snapshot input path without following symlinks.
# Input: one filesystem path string.
# Output: list of lstat fields, or an empty list when the path is unavailable.
sub _config_snapshot_lstat {
    my ( $self, $path ) = @_;
    return Time::HiRes::lstat($path);
}

# _config_snapshot_stat($path)
# Reads target metadata for a snapshot input path and reports missing or
# inaccessible targets to the caller through an empty list and $!.
# Input: one filesystem path string.
# Output: list of stat fields, or an empty list when the target is unavailable.
sub _config_snapshot_stat {
    my ( $self, $path ) = @_;
    return Time::HiRes::stat($path);
}

# _config_snapshot_open($path)
# Opens a config input as raw bytes so its content hash is independent of text
# decoding and platform newline translation.
# Input: one filesystem path string.
# Output: open filehandle, or undef with $! preserved when opening fails.
sub _config_snapshot_open {
    my ( $self, $path ) = @_;
    open my $fh, '<:raw', $path or return;
    return $fh;
}

# _config_snapshot_close($fh)
# Closes a raw config input after hashing so delayed filesystem errors remain
# visible to the caller.
# Input: open filehandle returned by _config_snapshot_open().
# Output: true when close succeeds, false with $! on failure.
sub _config_snapshot_close {
    my ( $self, $fh ) = @_;
    return CORE::close($fh);
}

# _config_snapshot_watcher()
# Constructs the optional native watcher once for cross-request configuration
# reuse. Missing XS support or an unsupported platform selects the portable metadata
# and SHA-256 validator; setup errors are reported by _request_config_snapshot().
# Its module is loaded by its canonical package name with this file's library
# root temporarily first in @INC, so request-time working-directory changes do
# not affect resolution or cause duplicate absolute and canonical %INC entries.
# Input: none.
# Output: watcher object or undef when no native watcher is available.
sub _config_snapshot_watcher {
    my ($self) = @_;
    return $self->{_config_snapshot_watcher}
      if ref( $self->{_config_snapshot_watcher} );
    return if $self->{_config_snapshot_watcher_unavailable};
    if ( !$INC{'Developer/Dashboard/IndicatorStore/Watch.pm'}
        && !Developer::Dashboard::IndicatorStore::Watch->can('new') )
    {
        my $library_root = dirname( dirname( dirname($MODULE_SOURCE_PATH) ) );
        local @INC = ( $library_root, @INC );
        require Developer::Dashboard::IndicatorStore::Watch;
    }
    my $watcher = Developer::Dashboard::IndicatorStore::Watch->new;
    if ( !$watcher ) {
        $self->{_config_snapshot_watcher_unavailable} = 1;
        return;
    }
    $self->{_config_snapshot_watcher} = $watcher;
    return $watcher;
}

# _config_snapshot_environment_signature()
# Captures process settings that select the configuration, runtime, home paths,
# and collector filter so changing them cannot reuse a snapshot for another
# configuration layout or indicator selection.
# Input: none; reads path-related environment values and the current directory.
# Output: deterministic, length-prefixed signature string.
sub _config_snapshot_environment_signature {
    my ($self) = @_;
    my @names = qw(
      HOME USERPROFILE HOMEDRIVE HOMEPATH
      DEVELOPER_DASHBOARD_RUNTIME_LAYERS DEVELOPER_DASHBOARD_CONFIGS
      DEVELOPER_DASHBOARD_CONFIG_OVERLAY DEVELOPER_DASHBOARD_CHECKERS
    );
    my $paths = $self->{pages};
    $paths = $paths->{paths} if ref($paths) eq 'Developer::Dashboard::PageStore';
    my $home = blessed($paths) && $paths->can('home') ? $paths->home : undef;
    my $cwd = current_working_directory();
    my $signature = "DASHBOARD_CONFIG_SNAPSHOT\0v1\0";

    for my $name (@names) {
        $signature .= 'E' . length($name) . ':' . $name;
        if ( !exists $ENV{$name} ) {
            $signature .= 'M';
            next;
        }
        if ( !defined $ENV{$name} ) {
            $signature .= 'U';
            next;
        }
        my $value = $ENV{$name};
        $signature .= 'D' . length($value) . ':' . $value;
    }

    $signature .= 'H';
    $signature .= defined $home ? 'D' . length($home) . ':' . $home : 'U';
    $signature .= 'C';
    $signature .= defined $cwd ? 'D' . length($cwd) . ':' . $cwd : 'U';

    return $signature;
}

# _config_snapshot_watch_paths($skill_entries_out)
# Builds a sorted set of existing directories whose mutations can change
# global, project, or installed-skill configuration. Missing targets are
# represented by their nearest existing ancestor so their later creation
# invalidates the snapshot as well.
# Input: optional array reference to receive installed skill entries from the
# same pass used to build the path inventory.
# Output: sorted array reference of unique watchable directory paths.
sub _config_snapshot_watch_paths {
    my ( $self, $skill_entries_out ) = @_;
    die "Config snapshot skill-entry output must be an array reference\n"
      if defined $skill_entries_out && ref($skill_entries_out) ne 'ARRAY';
    my $paths = $self->{pages};
    $paths = $paths->{paths} if ref($paths) eq 'Developer::Dashboard::PageStore';
    return [] if !blessed($paths) || !$paths->can('runtime_roots');

    my %watch;
    my $add = sub {
        my ($target) = @_;
        return if !defined $target || ref($target) || $target eq '';
        return if !_ancestor_walk_examinable($target);
        my $directory = $target;
        while ( !-d $directory ) {
            return if _ancestor_walk_at_bound($directory);
            my $parent = dirname($directory);
            return if $parent eq $directory;
            $directory = $parent;
        }
        # Canonicalise so the root is in native form: File::Basename::dirname
        # yields '/' for a forward-slash path even on Windows, but
        # File::Spec->rootdir is '\' there, and watch paths must match the
        # native form the rest of the code (and the tests) expect.
        $watch{ File::Spec->canonpath($directory) } = 1;
    };

    my @runtime_roots = $paths->runtime_roots;
    $add->($_) for @runtime_roots;
    $add->( _ancestor_walk_at_bound($_) ? undef : dirname($_) ) for grep { defined $_ && $_ ne '' } @runtime_roots;
    if ( ref($paths) eq 'Developer::Dashboard::PathRegistry' ) {
        $add->($_) for $paths->config_roots( runtime_roots => \@runtime_roots );
        $add->($_) for $paths->skills_roots( runtime_roots => \@runtime_roots );
    }
    else {
        $add->($_) for $paths->config_roots;
        $add->($_) for $paths->skills_roots;
    }

    my $cwd = $paths->can('current_working_directory')
      ? $paths->current_working_directory
      : current_working_directory();
    my $home = $paths->can('home') ? $paths->home : undef;
    my $project_root = $paths->can('current_project_root') ? $paths->current_project_root : undef;
    my $stop_dir;
    if ( defined $cwd && defined $home && $home ne ''
        && $paths->can('_same_or_descendant_path')
        && $paths->_same_or_descendant_path( $cwd, $home ) )
    {
        $stop_dir = $home;
    }
    elsif ( defined $cwd && defined $project_root && $project_root ne ''
        && $paths->can('_same_or_descendant_path')
        && $paths->_same_or_descendant_path( $cwd, $project_root ) )
    {
        $stop_dir = $project_root;
    }
    while ( defined $cwd && $cwd ne '' && defined $stop_dir ) {
        $add->($cwd);
        my $at_boundary = $cwd eq $stop_dir;
        if ( !$at_boundary && $paths->can('_path_identity') ) {
            $at_boundary = $paths->_path_identity($cwd) eq $paths->_path_identity($stop_dir);
        }
        last if $at_boundary;
        last if _ancestor_walk_at_bound($cwd);
        my $parent = dirname($cwd);
        last if $parent eq $cwd;
        $cwd = $parent;
    }

    if ( $paths->can('installed_skill_entries') ) {
        my @skill_entries = $paths->installed_skill_entries( include_disabled => 1 );
        @{$skill_entries_out} = @skill_entries if defined $skill_entries_out;
        for my $entry (@skill_entries) {
            next if ref($entry) ne 'HASH' || ref( $entry->{layers} ) ne 'ARRAY';
            for my $layer ( @{ $entry->{layers} } ) {
                next if !defined $layer || ref($layer) || $layer eq '';
                $add->($layer);
                $add->( File::Spec->catdir( $layer, 'config' ) );
                $add->( File::Spec->catdir( $layer, 'skills' ) );
            }
        }
    }
    if ( $paths->can('nested_skill_entries') ) {
        for my $entry ( $paths->nested_skill_entries( include_disabled => 1 ) ) {
            next if ref($entry) ne 'HASH' || !defined $entry->{dir} || ref( $entry->{dir} );
            $add->( $entry->{dir} );
            $add->( File::Spec->catdir( $entry->{dir}, 'config' ) );
            $add->( File::Spec->catdir( $entry->{dir}, 'skills' ) );
        }
    }
    $add->($project_root) if defined $project_root;

    return [ sort keys %watch ];
}

# _no_editor_response()
# Builds the read-only denial response used when bookmark editing is disabled.
# Input: none.
# Output: response array reference with a 403 plain-text error.
sub _no_editor_response {
    return [
        403,
        'text/plain; charset=utf-8',
        "Dashboard serve is running in read-only no-editor mode.\n",
    ];
}

# _no_editor_shell_or_standing()
# Issue 740: a browser GET refused read-only gets the shell;
# every POST and machine request keeps the standing plain 403.
# Input: none. Output: shell or standing 403 response.
sub _no_editor_shell_or_standing {
    my ($self) = @_;
    return _no_editor_response() if !$self->_browser_navigation;
    return _error_shell_response( 403, 'Editing is switched off',
        'This dashboard is running read-only, so pages can be viewed but not edited.' );
}

# handle(%args)
# Dispatches one normalized request with fresh, request-local runtime-layer,
# installed-skill, canonical path-identity, page-root, and page-root realpath inventories
# so route components share one filesystem view without repeating identical
# stable-root resolution. Candidate page paths are checked on every access.
# Input: path, query, method, headers, body, and remote address.
# Output: array reference of status code, content type, body, and optional headers hash.
sub handle {
    my ( $self, %args ) = @_;
    # Text inside, bytes only at the disk and the URL: PATH_INFO
    # arrives as unflagged UTF-8 bytes, and judged as bytes a
    # Chinese id never met the page, action or config named in
    # text, while content carried as bytes was upgraded byte by
    # byte beside text templates and left as mojibake. A path
    # that is no UTF-8 at all stands as it arrived and meets
    # validation in words.
    $args{path} = _utf8_text( $args{path} ) if defined $args{path};
    my $pages = $self->{pages};
    my $paths = ref($pages) eq 'Developer::Dashboard::PageStore' ? $pages->{paths} : undef;
    if ( ref($paths) eq 'Developer::Dashboard::PathRegistry' ) {
        local $paths->{_path_identity_scope} = {};
        local $paths->{_runtime_layer_candidate_scope} = {};
        local $paths->{_installed_skill_inventory_scope} = {};
        local $pages->{_page_roots_snapshot};
        local $pages->{_page_containment_root_realpaths} = {};
        local $pages->{_validated_nav_roots} = {};
        return $self->_handle_request_with_template_scope(%args);
    }
    return $self->_handle_request_with_template_scope(%args);
}

# _handle_request_with_template_scope(%args)
# Gives one web request a shared Template Toolkit service cache without retaining
# compiled include files after the request, so edits are visible next request.
# Input: normalized request arguments accepted by _handle_request().
# Output: the response array reference returned by _handle_request().
sub _handle_request_with_template_scope {
    my ( $self, %args ) = @_;
    my $runtime = $self->{runtime};
    if ( blessed($runtime) && $runtime->isa('Developer::Dashboard::PageRuntime') ) {
        local $runtime->{_template_processor_scope} = {};
        return $self->_handle_request(%args);
    }
    return $self->_handle_request(%args);
}

# _handle_request(%args)
# Dispatches a normalized request through route authorization and dispatch after
# handle() has established any applicable request-local filesystem inventories.
# Input: path, query, method, headers, body, and remote address.
# Output: array reference of status code, content type, body, and optional headers hash.
sub _handle_request {
    my ( $self, %args ) = @_;
    my $path   = $args{path} || '/';
    my $method = uc( $args{method} || 'GET' );
    local $self->{_request_web_settings};
    local $self->{_request_config_snapshot};

    # Cross-site defense first: even the pre-authorization special-case routes
    # below (the login form POST in particular) must never act on a foreign
    # browser context.
    my $csrf_response = $self->_csrf_rejection_response(%args);
    return $csrf_response if $csrf_response;

    if ( $path eq '/login' && $method eq 'POST' ) {
        return $self->login_response(%args);
    }
    if ( $path eq '/logout' ) {
        return $self->logout_response(%args);
    }
    if ( $path eq '/favicon.ico' ) {
        return $self->favicon_response(%args);
    }

    my $auth_response = $self->authorize_request(%args);
    return $auth_response if $auth_response;

    return $self->dispatch_request(%args);
}

# _request_trust_tier(%args)
# Classifies one normalized request into its browser trust tier.
# Every caller must go through here so the loopback-admin shortcut, the
# DEVELOPER_DASHBOARD_SSL_PROXIED lockout, and the configured local-only alias
# hosts are applied identically to authorization and to route decisions that
# depend on the tier.
# Input: normalized request headers and remote address.
# Output: trust tier string, currently 'admin' or 'helper'.
sub _request_trust_tier {
    my ( $self, %args ) = @_;
    my $headers = $args{headers} || {};
    my $config_has_web_settings = blessed( $self->{config} ) && $self->{config}->can('web_settings');
    return $self->{auth}->trust_tier(
        remote_addr          => $args{remote_addr},
        host                 => $headers->{host},
        ssl_proxied          => ( $ENV{DEVELOPER_DASHBOARD_SSL_PROXIED} ? 1 : 0 ),
        extra_loopback_hosts => (
            $config_has_web_settings
            ? ( $self->_web_settings->{ssl_subject_alt_names} || [] )
            : []
        ),
    );
}

# _validated_session(%args)
# The one session judgement both authorize seats share (issue 573): the
# record the cookie names must stand unexpired and remote-matched, and the
# account as it stands now must still hold the epoch copied into it at
# issue (Auth::session_stands). Rotation, removal, username reuse, an
# explicit revoke and a legacy epoch-less record therefore refuse on the
# ordinary routes and the registered Ajax route alike, and a refused Ajax
# session falls through to the API key check, whose path is unchanged.
# Input: normalized request headers and remote address.
# Output: session hash reference or undef.
sub _validated_session {
    my ( $self, %args ) = @_;
    my $headers = $args{headers} || {};
    my $session = $self->{sessions}->from_cookie( $headers->{cookie},
        remote_addr => $args{remote_addr} );
    return if !$session;
    return if !$self->{auth}->session_stands($session);
    return $session;
}

# authorize_request(%args)
# Authenticates one browser request and seeds the per-request context.
# Input: normalized request path, headers, and remote address.
# Output: undef when authorized, otherwise an HTTP response array reference.
sub authorize_request {
    my ( $self, %args ) = @_;
    # Issue 656: the same one text decode dispatch_request makes,
    # made here too because the Dancer routes call this direct
    # with PATH_INFO as bytes. Judged as bytes, a Chinese handler
    # never met the allowlist entry naming it in text, and the
    # spelling authorised was not the spelling dispatch executed.
    # Flagged text and a path that is no UTF-8 stand as arrived.
    $args{path} = _utf8_text( $args{path} ) if defined $args{path};
    my $headers = $args{headers} || {};

    # The cross-site rejection sits before tier classification so one
    # mechanism covers the loopback-admin shortcut, helper sessions, and the
    # machine api tier alike; route adapters that call this method directly
    # (bypassing handle) get the same defense.
    my $csrf_response = $self->_csrf_rejection_response(%args);
    return $csrf_response if $csrf_response;

    my $tier = $self->_request_trust_tier(%args);
    my $session;
    my $api_context;

    if ( $tier ne 'admin' ) {
        if ( $self->_api_route_registered( $args{path} ) ) {
            $session = $self->_validated_session(%args);
            if ( !$session ) {
                $api_context = $self->_authorize_api_request(%args);
                return $self->_api_forbidden_response if !$api_context;
            }
        }
        else {
            return $self->_helper_access_disabled_response
              if !$self->{auth}->helper_users_enabled;
            $session = $self->_validated_session(%args);
            if ( !$session ) {
                return [
                    401,
                    'text/html; charset=utf-8',
                    $self->{auth}->login_page(
                        redirect_to => $self->_login_redirect_target(%args),
                    ),
                ];
            }
        }
    }

    $self->{_current_request_context} = {
        tier        => $api_context ? 'api' : $tier,
        remote_addr => $args{remote_addr} || '',
        host        => $headers->{host} || '',
        username    => ref($session) eq 'HASH' ? ( $session->{username} || '' ) : '',
        role        => $api_context ? 'api' : ( ref($session) eq 'HASH' ? ( $session->{role} || '' ) : '' ),
        api_key     => $api_context ? ( $api_context->{api_key} || '' ) : '',
    };
    return;
}

# dispatch_request(%args)
# Routes one authorized normalized request to the matching service method.
# Input: path, query, method, headers, body, and remote address.
# Output: array reference of status code, content type, body, and optional headers hash.
sub dispatch_request {
    my ( $self, %args ) = @_;
    # The one path decode stands where every server arrives,
    # never handle() alone: the real Dancer2 dispatch calls
    # this direct with PATH_INFO percent-decoded once as bytes,
    # so a cafe action id in text met byte spelling and 404ed
    # on the server a browser talks to. Flagged text and a path
    # that is no UTF-8 stand as they arrived, so an internal
    # forward or handle()'s own decode is never decoded twice.
    $args{path} = _utf8_text( $args{path} ) if defined $args{path};
    my $path   = $args{path} || '/';
    my $method = uc( $args{method} || 'GET' );
    # Issue 740: the outermost request decides the error shell;
    # a bookmark forward re-dispatched as GET inherits it whole.
    local $self->{_error_shell_request} = $self->{_error_shell_request} || \%args;

    # no_editor is enforced at the execution boundary, before route-specific
    # handlers can run an Ajax file, stop a singleton, or dispatch an action.
    # Static, status, skill-page, and saved-page render requests remain readable.
    my $readonly_route = $path eq '/ajax' || $path =~ m{\A/ajax/}
      || ( $method eq 'POST' && $path eq '/action' )
      || ( $method eq 'POST' && $path =~ m{\A/app/.+/action/[^/]+\z} );
    return $self->_no_editor_shell_or_standing
      if $readonly_route && $self->_editor_disabled;

    if ( $path =~ m{^/app/(.+)$} ) {
        # PATH_INFO stands decoded once already, and validation
        # judges one decode past it. Decoding again here judged a
        # third spelling the save never did, so a double-encoded
        # BOOKMARK was acknowledged and then answered 400 at the
        # destination it named.
        my $invalid_id = $self->_invalid_saved_page_id_response($1);
        return $self->_browser_navigation
          ? _error_shell_response( 400, 'Invalid page id',
              'That address cannot be a page. Check the address, or go to the dashboard.' )
          : $invalid_id
          if $invalid_id;
    }

    # Issue 866 D1/D2: a runtime custom route declared for this exact
    # path is an operator override, not a fallback. It is served before
    # the built-in patterns, so a built-in pattern no longer shadows a
    # declared custom path and a built-in handler's result (404
    # included) no longer stands over one. Skill custom routes keep
    # the fallback order at the end of this dispatch, and a custom
    # route's own re-dispatch (which carries its kind in the target
    # path) does not re-enter this check.
    if ( $method eq 'GET' && $path ne '/' && !$self->{_custom_route_redispatch} ) {
        my $early_spec = $self->_skill_dispatcher->resolve_custom_route_path($path);
        if ( $early_spec && ( $early_spec->{skill_name} // '' ) eq '' ) {
            my $early_route = $self->_custom_skill_route_response( %args, route_path => $path );
            return $early_route if $early_route;
        }
    }

    return $self->root_response(%args) if $path eq '/';
    return $self->authorized_login_redirect_response(%args) if $path eq '/login';
    return $self->apps_redirect_response(%args) if $path eq '/apps';
    return $self->legacy_ajax_response(%args) if $path eq '/ajax';
    return $self->ajax_singleton_stop_response(%args) if $path eq '/ajax/singleton/stop';
    # Issue 656: PATH_INFO was percent-decoded exactly once by the
    # server, and that is the only decode. Decoding the capture
    # again here turned a wire %252F into a slash inside the app,
    # so the file executed or served was never the file the
    # authorised spelling named, and a literal percent in a
    # static name was walked straight past. The capture stands
    # as it arrived, ajax and static alike.
    if ( $path =~ m{^/ajax/(.+)$} ) {
        return $self->prefixed_ajax_file_response( ajax_path => $1, %args );
    }
    return $self->status_response(%args) if $path eq '/system/status';
    return $self->jquery_js_response(%args) if $path eq '/js/jquery.js' || $path eq '/js/jquery-4.0.0.min.js';
    return $self->websocket_js_response(%args) if $path eq '/js/websocket.js';
    return $self->marked_js_response(%args) if $path eq '/marked.min.js';
    return $self->tiff_js_response(%args) if $path eq '/tiff.min.js';
    return $self->loading_image_response(%args) if $path eq '/loading.webp';
    if ( $path =~ m{^/(js|css|others)/(.+)$} ) {
        return $self->prefixed_static_file_response( type => $1, file => $2, %args );
    }
    # Issue 612: Play posts the typed instruction to the button's
    # data-play-url carrying its own dd_play marker in the query.
    # The marker, never an instruction field alone, names the
    # editor save, so an ordinary POST a saved URL bookmark
    # forwards keeps the legacy path untouched however its fields
    # are spelled. The marked save is judged before the source,
    # edit and action matchers below, because a nested id can end
    # in any of those shapes (team/source, team/action/run) and
    # the full id is the bookmark Play saves. It takes the editor
    # POST path whole: stored first, then answered in the mode
    # the form carries.
    if ( $method eq 'POST' && $path =~ m{^/app/(.+)$} ) {
        my $play_id = $1;
        my ( $params, $body_params ) = $self->_request_params(%args);
        return $self->page_edit_post_response( id => $play_id, %args )
          if ( $params->{dd_play} // '' ) eq '1' && exists $body_params->{instruction};
    }
    # Issue 612 main path: after a blur autosave Play only
    # navigates, and a plain GET for team/source or team/edit
    # meets the source or editor matcher, never the render. The
    # render marker names the full id, judged first.
    if ( $method eq 'GET' && $path =~ m{^/app/(.+)$} ) {
        my $render_id = $1;
        my ($params) = $self->_request_params(%args);
        if ( ( $params->{dd_render} // '' ) eq '1'
            && ( $render_id !~ m{/(?:edit|source)\z}
              && $render_id !~ m{/action/[^/]+\z}
              || $self->_named_page_exists($render_id) ) )
        {
            # The marker names a nested render only where that
            # page stands, saved or skill alike: a skill shipping
            # edit or source dashboards beside its index stands
            # whole, and an ordinary editor or source carrying it,
            # no such nested page on disk, is that editor or source
            # whole, never a 404 for an id nobody named.
            return $self->legacy_app_response( id => $render_id, %args );
        }
    }
    if ( $path =~ m{^/app/(.+)/source$} ) {
        return $self->page_source_response( id => $1, %args );
    }
    if ( $path =~ m{^/app/(.+)/edit$} && $method eq 'POST' ) {
        return $self->page_edit_post_response( id => $1, %args );
    }
    if ( $path =~ m{^/app/(.+)/edit$} ) {
        return $self->page_edit_response( id => $1, %args );
    }
    if ( $path =~ m{^/app/(.+)/action/([^/]+)$} && $method eq 'POST' ) {
        return $self->page_action_response( id => $1, action_id => $2, %args );
    }
    if ( $path =~ m{^/app/(.+)$} ) {
        return $self->legacy_app_response( id => $1, %args );
    }
    if ( $path =~ m{^/skill/(.+)$} ) {
        my @segments = grep { $_ ne '' } split m{/+}, $1;
        my $spec = $self->_resolve_skill_route_spec(@segments);
        my @route_segments = $spec ? @{ $spec->{route_segments} || [] } : ();
        if ( $spec && ( @route_segments || $spec->{skill_name} =~ m{/} ) ) {
            my $route_path = @route_segments ? join( '/', @route_segments ) : '';
            my $route_id   = $route_path ne '' ? $route_path : 'index';
            return $self->skill_route_response(
                skill_name => $spec->{skill_name},
                route      => $route_id,
                route_path => $route_path,
                %args,
            );
        }
        if ( $path =~ m{^/skill/([^/]+)/(.+)$} ) {
            return $self->skill_route_response( skill_name => $1, route => $2, %args );
        }
    }
    return $self->transient_action_response(%args) if $path eq '/action' && $method eq 'POST';
    my $custom_spec = $self->_skill_dispatcher->resolve_custom_route_path($path);
    if ( $custom_spec && ( $custom_spec->{kind} || '' ) eq 'ajax'
        && $self->_editor_disabled )
    {
        return $self->_no_editor_shell_or_standing;
    }
    if ( my $custom_route = $self->_custom_skill_route_response( %args, route_path => $path ) ) {
        return $custom_route;
    }

    return $self->_not_found_shell_or_standing($path);
}

# _invalid_saved_page_id_response($id)
# Converts PageStore's saved-id containment rejection into an authorized route response.
# Input: saved page id captured from an /app route.
# Output: undef for a valid id, otherwise a 400 plain-text response.
sub _invalid_saved_page_id_response {
    my ( $self, $id ) = @_;
    return if !$self->{pages}->can('page_file');
    my $ok = eval { $self->{pages}->page_file($id); 1 };
    return if $ok;
    die $@ if $@ !~ /Invalid page (?:id|path)/;
    return [ 400, 'text/plain; charset=utf-8', "Invalid page id\n" ];
}

# _saved_page_error_response($error)
# Converts PageStore containment failures at body-derived write boundaries into
# a fixed client response without exposing filesystem details or source lines.
# Input: caught exception string.
# Output: 400 response for invalid page ids/paths, otherwise undef.
# _instruction_page_or_undef($instruction)
# Issue 612: an empty or sectionless instruction is a client
# refusal in words, never a parser death carrying a path and a
# module line to the browser.
sub _instruction_page_or_undef {
    my ($instruction) = @_;
    my $page = eval { Developer::Dashboard::PageDocument->from_instruction($instruction) };
    return $page;
}

sub _invalid_instruction_response {
    return [ 400, 'text/plain; charset=utf-8',
        "Invalid instruction: no sections, nothing was saved\n" ];
}

# _invalid_mode_response()
# Issue 658: an unknown mode, or a query and body mode that
# disagree, refuses before anything is saved or prepared. The
# words name no page and carry none of it, so the refusal can
# never be the disclosure the mode was reaching for.
# Input: none. Output: 400 plain-text response.
sub _invalid_mode_response {
    return [ 400, 'text/plain; charset=utf-8', "Invalid mode\n" ];
}

sub _saved_page_error_response {
    my ( $self, $error ) = @_;
    return if !defined $error || $error !~ /Invalid page (?:id|path)/;
    return [ 400, 'text/plain; charset=utf-8', "Invalid page id\n" ];
}

# _refused_save_editor_response(%args)
# Issue 651: a refused form save answers the editor standing,
# never a plain 400 replacing it. The typed text is the user's
# only copy, so it comes back whole and editable with the
# refusal in words above it, at the same 400 the save earned.
# Nothing is prepared or executed: a page the server would not
# store runs no CODE on its way back. The routes stand where the
# user was, never at the typed id, which may name a directory,
# a dot segment or nothing a URL can hold. The text is marked
# unsaved in the served script, or a second Play would believe
# what loaded and bare-GET the old page over the refusal.
# Input: page (optional), instruction, words, route id, request,
# and optionally the earned status and source kind: a transient
# 403 and a skill 409 keep their own status, never flattened to
# the 400 an invalid save earned, and a skill page keeps its
# skill routes instead of being spelled a saved page it is not.
# Output: editor HTML response at that status.
sub _refused_save_editor_response {
    my ( $self, %args ) = @_;
    my $page = $args{page} || Developer::Dashboard::PageDocument->new(
        title       => 'Developer Dashboard',
        description => '',
        meta        => { source_kind => 'transient', source_format => 'legacy' },
    );
    $page->{meta}{raw_instruction} = $args{instruction};
    $page->{meta}{editor_notice}   = $args{words};
    # Issue 651, Hugo scan: an unsaved refusal is the user's only
    # copy, not a page they chose to share. It mints no transient
    # token in either config, or the typed text would leave the
    # body for history, logs and any later Referer.
    $page->{meta}{refused_unsaved} = 1;
    # Issue 627 seam, every refusal alike: the editor a refusal
    # lands the user in follows the base the refused carrier
    # followed, never the disk as it stands now. An ordering
    # refusal re-serving the moved disk would hand the stale tab
    # the key, and so would a refusal for an invalid BOOKMARK or
    # sectionless text over a moved disk - the correction is
    # still stale text. The field is re-minted under a fresh
    # editor token in _ordering_field_html, so the own-carrier
    # road can never win a refused editor back over its own
    # newer save, however its script sequences the next press.
    my $incoming = $args{ordering};
    if ( !defined $incoming && $args{body_params}
        && ref( $self->_editor_ordering( $args{body_params} ) ) )
    {
        $incoming = $args{body_params}{dd_ordering} // '';
        $incoming = $incoming->[-1] // '' if ref($incoming) eq 'ARRAY';
    }
    $page->{meta}{refused_ordering} = $incoming if defined $incoming;
    if ( defined $args{route_id} && $args{route_id} ne '' ) {
        $page->{id} = $args{route_id};
        if ( ( $args{source_kind} // '' ) eq 'skill' ) {
            $page->{meta}{source_kind} = 'skill';
            $self->_decorate_skill_page_routes($page);
        }
        else {
            $page->{meta}{source_kind} = 'saved';
            delete @{$page->{meta}}{qw(edit_route render_route source_route form_action)};
        }
    }
    else {
        $page->{id} = undef;
        $page->{meta}{source_kind} = 'transient';
    }
    $page = $self->_page_with_runtime_state(
        $page,
        path        => $args{path} || '/',
        remote_addr => $args{remote_addr},
        headers     => $args{headers} || {},
    );
    return [ $args{status} || 400, 'text/html; charset=utf-8', $self->_edit_html($page) ];
}

# The refusal words, one spelling wherever a form save meets
# them. The fixed first clause names no filesystem detail: a
# directory, a dot segment and a containment escape all answer
# the same, exactly as the plain 400 did.
sub _invalid_page_id_words {
    return 'Invalid page id: this save was refused and nothing was saved. '
      . 'Your edit stands below - fix the BOOKMARK and try again.';
}

sub _invalid_instruction_words {
    return 'Invalid instruction: no sections, nothing was saved. '
      . 'Your edit stands below.';
}

# _helper_access_disabled_response()
# Builds the outsider-access denial used before any helper user exists.
# Input: none.
# Output: response array reference with a bare 401 plain-text error body.
sub _helper_access_disabled_response {
    return [
        401,
        'text/plain; charset=utf-8',
        '',
    ];
}

# _api_forbidden_response()
# Builds the machine-auth denial used for registered API ajax routes.
# Input: none.
# Output: response array reference with a 403 JSON forbidden payload.
sub _api_forbidden_response {
    return [
        403,
        'application/json; charset=utf-8',
        json_encode( { status => 'forbidden' } ),
    ];
}

# _api_route_registered($path)
# Reports whether one request path is covered by any layered config/api.json allowlist.
# Input: request path string.
# Output: boolean true when one API client entry explicitly allows the path.
sub _api_route_registered {
    my ( $self, $path ) = @_;
    return 0 if !defined $path || $path !~ m{\A/ajax(?:/|\z)};
    my $api_keys = $self->_api_keys;
    for my $entry ( values %{$api_keys} ) {
        next if ref($entry) ne 'HASH';
        next if ref( $entry->{ajax} ) ne 'ARRAY';
        return 1 if scalar grep { $_ eq $path } @{ $entry->{ajax} };
    }
    return 0;
}

# _authorize_api_request(%args)
# Validates x-dd-api-key and x-dd-api-secret headers for one registered ajax route.
# Input: normalized request path and headers.
# Output: hash reference with api_key when authorized, otherwise undef.
sub _authorize_api_request {
    my ( $self, %args ) = @_;
    my $headers = $args{headers} || {};
    my $api_key = defined $headers->{'x-dd-api-key'} && !ref( $headers->{'x-dd-api-key'} )
      ? $headers->{'x-dd-api-key'}
      : '';
    my $api_secret = defined $headers->{'x-dd-api-secret'} && !ref( $headers->{'x-dd-api-secret'} )
      ? $headers->{'x-dd-api-secret'}
      : '';
    return undef if $api_key eq '' || $api_secret eq '';
    my $api_keys = $self->_api_keys;
    my $entry = $api_keys->{$api_key};
    return undef if ref($entry) ne 'HASH';
    return undef if ref( $entry->{ajax} ) ne 'ARRAY';
    return undef if !( scalar grep { $_ eq ( $args{path} || '' ) } @{ $entry->{ajax} } );
    # DD-604: compare via the same constant-time helper Auth.pm::verify_user
    # already uses for password-hash verification - a bare `ne` short-circuits
    # at the first differing byte, leaking how many leading characters of the
    # client-supplied secret matched through response timing.
    return undef if !Developer::Dashboard::Auth::_secure_compare( sha256_hex($api_secret), $entry->{secret} || '' );
    return { api_key => $api_key };
}

# _api_keys()
# Returns the layered API auth config when a config service is available.
# Input: none.
# Output: hash reference keyed by API client name.
sub _api_keys {
    my ($self) = @_;
    return {} if !blessed( $self->{config} ) || !$self->{config}->can('api_keys');
    my $api_keys = $self->{config}->api_keys;
    return ref($api_keys) eq 'HASH' ? $api_keys : {};
}

# _handle_login(%args)
# Processes helper login form submissions and issues a session cookie.
# Input: request body and remote address.
# Output: response array reference.
sub _handle_login {
    my ( $self, %args ) = @_;
    my %form = _parse_query( $args{body} );
    my $redirect_to = $self->_sanitize_redirect_target( $form{redirect_to} );
    return $self->_helper_access_disabled_response
      if !$self->{auth}->helper_users_enabled;
    my $user = $self->{auth}->verify_user(
        username => $form{username},
        password => $form{password},
    );

    if ( !$user ) {
        return [
            401,
            'text/html; charset=utf-8',
            $self->{auth}->login_page(
                message     => 'Invalid username or password.',
                failed      => 1,
                username    => $form{username},
                redirect_to => $redirect_to,
            ),
        ];
    }

    if ( !defined $user->{session_epoch} || ref $user->{session_epoch} || $user->{session_epoch} eq '' ) {
        # Issue 573: a legacy account mints its epoch on successful login;
        # when that write failed there is no epoch to bind, and the login is
        # refused in words rather than issuing a session born invalid.
        return [
            500,
            'text/plain; charset=utf-8',
            "Login refused: unable to store the session epoch for this account\n",
        ];
    }
    my $session = $self->{sessions}->create(
        username      => $user->{username},
        role          => $user->{role},
        remote_addr   => $args{remote_addr},
        session_epoch => $user->{session_epoch},
    );

    return [
        302,
        'text/plain; charset=utf-8',
        "Redirecting\n",
        {
            'Location'   => $redirect_to,    # _sanitize_redirect_target always yields a non-empty target
            'Set-Cookie' => _session_cookie( $session->{session_id}, _request_is_secure() ),
        },
    ];
}

# login_response(%args)
# Executes the helper login submission route. The route adapter calls this
# without authorization (a login cannot require a session), so the cross-site
# rejection runs here directly: a foreign page must not be able to log a
# victim into an attacker-chosen helper account (login CSRF).
# Input: normalized request method, headers, body, and remote address.
# Output: response array reference.
sub login_response {
    my ( $self, %args ) = @_;
    my $csrf_response = $self->_csrf_rejection_response(%args);
    return $csrf_response if $csrf_response;
    return $self->_handle_login(
        body        => defined $args{body} ? $args{body} : '',
        remote_addr => $args{remote_addr},
    );
}

# _post_logout_location(%args)
# Chooses the route one logged-out client is sent to next.
# The loopback-admin tier is authorized without a session and therefore never
# receives the helper login challenge, so /login is not a page it can use; send
# it to the dashboard home route instead. Every challenged tier still goes to
# /login, where the auth layer renders the login form. The target is derived
# only from the trust tier, never from request-supplied input.
# Input: normalized request headers and remote address.
# Output: local redirect target path string.
sub _post_logout_location {
    my ( $self, %args ) = @_;
    return $self->_request_trust_tier(%args) eq 'admin' ? '/' : '/login';
}

# logout_response(%args)
# Executes the logout route and expires any active helper session.
# Input: normalized request headers and remote address.
# Output: response array reference.
sub logout_response {
    my ( $self, %args ) = @_;
    # DD-605: the Dancer2 route for GET /logout calls this method directly
    # via _run_backend, bypassing handle() and its CSRF fetch-metadata check
    # entirely - the same architectural exposure POST /login has, which
    # login_response() already compensates for with this exact guard.
    my $csrf_response = $self->_csrf_rejection_response(%args);
    return $csrf_response if $csrf_response;
    # Issue 863: HEAD is a safe method, so a HEAD /logout must
    # never end a session. It is answered with the redirect the
    # GET road gives, but the presented session stands and no
    # cookie is expired: the deletion and the expired cookie
    # below belong to the state-changing road alone. The guard
    # stands here, in the one method both seats call, so the
    # backend and the served Dancer route answer alike.
    if ( uc( $args{method} || 'GET' ) eq 'HEAD' ) {
        return [
            302,
            'text/plain; charset=utf-8',
            "Redirecting\n",
            { 'Location' => $self->_post_logout_location(%args) },
        ];
    }
    my $headers = $args{headers} || {};
    # Issue 573: logout ends the presented session only. The account is
    # kept, the user's other sessions stand until expiry or revoke, and no
    # standing account is required - a revoked, legacy or gone-account
    # session can still end its own record, so this seat deliberately does
    # not run the account check. A deletion storage refuses is answered by
    # name, never the clean redirect beside a live session.
    my $session = $self->{sessions}->from_cookie( $headers->{cookie}, remote_addr => $args{remote_addr} );
    {
        # No readable session is not always no session: a record that
        # stands but cannot be opened fails closed in from_cookie, and
        # logout must still end it by the presented id, or answer the
        # refused deletion by name - never the clean redirect beside a
        # session that works again once storage recovers.
        my $deleted = eval {
            $session
              ? $self->{sessions}->delete( $session->{session_id} )
              : $self->{sessions}->delete_unreadable_presented( $headers->{cookie}, remote_addr => $args{remote_addr} );
            1;
        };
        if ( !$deleted ) {
            return [
                500,
                'text/plain; charset=utf-8',
                "Logout failed: unable to delete the presented session record\n",
            ];
        }
    }
    return [
        302,
        'text/plain; charset=utf-8',
        "Redirecting\n",
        {
            'Location'   => $self->_post_logout_location(%args),
            'Set-Cookie' => _expired_session_cookie(),
        },
    ];
}

# authorized_login_redirect_response(%args)
# Executes the login route for a request that is already authorized.
# handle() intercepts POST /login before authorization, and an unauthorized
# client is answered by authorize_request with the 401 login challenge, so a
# request that reaches this route has nothing left to log in to. Send it to the
# dashboard home route rather than leaving /login without a GET handler, which
# dead-ended the loopback-admin tier on a bare 404.
# Input: normalized request arguments (unused; the target is a fixed local path).
# Output: response array reference with a 302 to the dashboard home route.
sub authorized_login_redirect_response {
    my ( $self, %args ) = @_;
    return [
        302,
        'text/plain; charset=utf-8',
        "Redirecting\n",
        { Location => '/' },
    ];
}

# root_response(%args)
# Executes the root route for saved index redirects, blank editor, transient, and saved-from-root pages.
# Input: normalized request path, query, body, headers, and remote address.
# Output: response array reference.
sub root_response {
    my ( $self, %args ) = @_;
    local $self->{_error_shell_request} = $self->{_error_shell_request} || \%args;
    my ( $params, $body_params ) = $self->_request_params(%args);
    my $path = $args{path} || '/';
    my $headers = $args{headers} || {};

    if ( ( $body_params->{dd_autosave} // '' ) eq '1' && !exists $body_params->{instruction} ) {
        return $self->_autosave_ack_response( 400, undef, 'instruction missing' );
    }
    if ( exists $body_params->{instruction} || exists $params->{instruction} ) {
        # Issue 658: the mode is judged before the instruction
        # is parsed, saved or prepared, autosave included, so a
        # bad mode stores nothing and runs nothing, and before
        # no-editor too: an invalid, contradicted or differing
        # duplicate mode is 400 first, the 403 being the answer
        # to a mode the route accepted.
        my ( $mode, $bad_mode ) = page_request_mode( $params, $body_params );
        return _invalid_mode_response() if $bad_mode;
        return $self->_no_editor_shell_or_standing if $self->_editor_disabled;
        $mode ||= 'edit';
        my $instruction = exists $body_params->{instruction} ? $body_params->{instruction} : $params->{instruction};
        my $page = _instruction_page_or_undef($instruction);
        if ( !$page ) {
            return _invalid_instruction_response()
              if ( $body_params->{dd_autosave} // '' ) eq '1';
            return $self->_refused_save_editor_response(
                instruction => $instruction,
                words       => _invalid_instruction_words(),
                path        => $path,
                remote_addr => $args{remote_addr},
                headers     => $headers,
                body_params => $body_params,
            );
        }
        $page->{meta}{raw_instruction} = $instruction;
        my $page_id = $page->id // '';
        if ( $page_id eq '' && !_transient_url_tokens_allowed() ) {
            # Issues 651 and 672: the default config and a page
            # with no BOOKMARK yet - the first thing a new user
            # types. The autosave post alone is structured, so
            # the editor can name the cause; a query-string
            # instruction keeps the plain machine refusal; a form
            # Play or Save is refused into the editor standing at
            # the 403 it earned, typed whole.
            return $self->_autosave_ack_response( 403, undef, 'no BOOKMARK to save' )
              if ( $body_params->{dd_autosave} // '' ) eq '1';
            return _transient_url_forbidden_response()
              if !exists $body_params->{instruction};
            return $self->_refused_save_editor_response(
                page        => $page,
                instruction => $instruction,
                status      => 403,
                words       => 'Transient token URLs are disabled: this page has no BOOKMARK, '
                  . 'so nothing was saved or rendered. Your edit stands below - '
                  . 'add a BOOKMARK and try again.',
                path        => $path,
                remote_addr => $args{remote_addr},
                headers     => $headers,
                body_params => $body_params,
            );
        }
        my $source_kind = 'transient';
        my $revision;
        if ( exists $body_params->{instruction} && $page_id ne '' ) {
            my @outcome = eval { $self->_save_editor_page( $page, $body_params ) };
            if ( !@outcome ) {
                my $invalid = $self->_saved_page_error_response($@);
                die $@ if !$invalid;
                return $invalid if ( $body_params->{dd_autosave} // '' ) eq '1';
                return $self->_refused_save_editor_response(
                    page        => $page,
                    instruction => $instruction,
                    words       => _invalid_page_id_words(),
                    path        => $path,
                    remote_addr => $args{remote_addr},
                    headers     => $headers,
                    body_params => $body_params,
                );
            }
            if ( !$outcome[0] && defined $outcome[2] ) {
                # Issue 725: autosave is told in its own JSON, a
                # form save keeps the typed text standing in the
                # refused editor at 409, nothing executed.
                return $self->_autosave_ack_response( 409, undef, $outcome[2] )
                  if ( $body_params->{dd_autosave} // '' ) eq '1';
                return $self->_refused_save_editor_response(
                    page        => $page,
                    instruction => $instruction,
                    status      => 409,
                    words       => $outcome[2],
                    path        => $path,
                    remote_addr => $args{remote_addr},
                    headers     => $headers,
                    body_params => $body_params,
                );
            }
            if ( !$outcome[0] ) {
                return $self->_ordering_conflict_response(1)
                  if ( $body_params->{dd_autosave} // '' ) eq '1';
                my $refused = $self->_form_ordering_conflict_response(
                    page        => $page,
                    instruction => $instruction,
                    body_params => $body_params,
                    path        => $path,
                    remote_addr => $args{remote_addr},
                    headers     => $headers,
                );
                return $refused || $self->_ordering_conflict_response(0);
            }
            $revision    = $outcome[1];
            $source_kind = 'saved';
        }
        if ( ( $body_params->{dd_autosave} // '' ) eq '1' ) {
            return $source_kind eq 'saved'
              ? $self->_autosave_ack_response( 200, $page_id, undef, $revision )
              : $self->_autosave_ack_response( 409, undef, 'no BOOKMARK to save' );
        }
        $page->{meta}{source_kind} = $source_kind;
        # Issue 651, gated on the judged $mode above (issue 658:
        # a raw mode re-read never stands): the blank editor is
        # the rename fault one route earlier. A page that had
        # no id at all, named by
        # its BOOKMARK and saved whole, lands where it was
        # written on the same terms as a page_edit rename, never
        # rendering the new page at the root it was typed into.
        # Before any preparation, so CODE runs once on the GET
        # that lands. A transient page, a Save and the token
        # road below answer exactly as they did.
        if ( $mode eq 'render' && $source_kind eq 'saved' ) {
            my $redirect = $self->_saved_render_redirect_response( $page->id );
            return $redirect if $redirect;
        }
        $page = $self->_page_with_runtime_state(
            $page,
            query_params => $params,
            body_params  => $body_params,
            path         => $path,
            remote_addr  => $args{remote_addr},
            headers      => $headers,
        );
        # Issue 658: only render prepares the page. Preparation
        # runs the CODE blocks and the templates, EVAL_PERL and
        # the eval helper included, so an editor or a source
        # view that prepared first was a parameterised execution
        # face, and hanging CODE made the editor unopenable.
        $page = $self->{runtime}->prepare_page(
            page            => $page,
            source          => $source_kind,
            runtime_context => { params => { %{$params}, %{$body_params} } },
          )
          if $mode eq 'render';
        return $self->_page_response( $page, $mode );
    }

    my $root_token = defined $params->{token} && length $params->{token}
      ? $params->{token}
      : defined $body_params->{token} && length $body_params->{token}
      ? $body_params->{token}
      : undef;
    # The request parser has already decoded one form-encoding layer. A
    # re-encoded token leaves one percent-escaped layer behind; normalise that
    # bounded remainder before any transient-page handling.
    $root_token = uri_unescape($root_token)
      if defined $root_token && $root_token =~ /%[0-9A-Fa-f]{2}/;
    if ( defined $root_token ) { my $token = $root_token;
        my ( $mode, $bad_mode ) = page_request_mode( $params, $body_params );
        return _invalid_mode_response() if $bad_mode;
        # Issue 740: the root token road alone shells for a
        # browser, real and garbage tokens byte-identical and
        # the token nowhere in it; the query-instruction and
        # Ajax transient refusals keep their standing bytes.
        return $self->_browser_navigation
          ? _error_shell_response( 403, 'This link needs token URLs switched on',
              'The owner can switch them on with DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS=1.' )
          : _transient_url_forbidden_response()
          if !_transient_url_tokens_allowed();
        my $instruction = eval { decode_payload($token) };
        return _invalid_instruction_response() if !defined $instruction || $instruction eq '';
        my $candidate = _instruction_page_or_undef($instruction);
        return _invalid_instruction_response() if !$candidate;
        my $codes = $candidate->{meta}{codes};
        return $self->_no_editor_shell_or_standing
          if $self->_editor_disabled
          && ref($codes) eq 'ARRAY' && @{$codes};
        return _transient_code_token_response()
          if ref($codes) eq 'ARRAY' && @{$codes};
        my $transient_body = $candidate->{layout}{body};
        my $has_template = !ref($transient_body) && defined $transient_body
          && index( $transient_body, '[%' ) >= 0;
        return $self->_no_editor_shell_or_standing
          if $has_template && $self->_editor_disabled;
        return _transient_code_token_response() if $has_template;
        my $page = $self->{pages}->load_transient_page($token);
        # Issue 658: judged before the page is even loaded, the
        # body beside the query, so an unknown or contradicted
        # mode refuses without executing first, no-editor
        # included; source under no-editor keeps its 403.
        $mode ||= 'edit';
        return $self->_no_editor_shell_or_standing if $self->_editor_disabled && $mode eq 'source';
        $mode = 'render' if $self->_editor_disabled && $mode eq 'edit';
        $page->{meta}{raw_instruction} = $page->canonical_instruction;
        $page = $self->_page_with_runtime_state(
            $page,
            query_params => $params,
            body_params  => $body_params,
            path         => $path,
            remote_addr  => $args{remote_addr},
            headers      => $headers,
        );
        $page = $self->{runtime}->prepare_page(
            page            => $page,
            source          => 'transient',
            runtime_context => { params => { %{$params}, %{$body_params} } },
          )
          if $mode eq 'render';
        return $self->_page_response( $page, $mode );
    }

    # The recovery link from an uneditable entry must reach the
    # blank editor even when the normal root redirects to a saved
    # index page. Other root requests keep their usual redirect.
    return $self->_blank_editor_response
      if defined $params->{new_page} && $params->{new_page} eq '1';

    if ( $self->_saved_page_exists('index') ) {
        return [
            302,
            'text/plain; charset=utf-8',
            "Redirecting\n",
            { Location => '/app/index' },
        ];
    }

    return $self->_no_editor_shell_or_standing if $self->_editor_disabled;
    return $self->_blank_editor_response;
}

# apps_redirect_response(%args)
# Executes the `/apps` compatibility redirect route.
# Input: normalized request arguments.
# Output: response array reference.
sub apps_redirect_response {
    my ( $self, %args ) = @_;
    return [
        302,
        'text/plain; charset=utf-8',
        "Redirecting\n",
        { Location => '/app/index' },
    ];
}

# legacy_ajax_response(%args)
# Executes the `/ajax` route using query and body parameters from one request.
# Input: normalized request query, body, headers, and remote address.
# Output: response array reference.
sub legacy_ajax_response {
    my ( $self, %args ) = @_;
    return $self->_no_editor_shell_or_standing if $self->_editor_disabled;
    my ( $params, $body_params ) = $self->_request_params(%args);
    my %request_params = ( %{$params}, %{$body_params} );
    return _transient_code_token_response()
      if ( $request_params{file} // '' ) eq ''
      && defined $request_params{token} && length $request_params{token};
    return _transient_url_forbidden_response() if !$self->_legacy_ajax_allowed( \%request_params );
    return $self->_legacy_ajax_response(
        params       => \%request_params,
        remote_addr  => $args{remote_addr},
        headers      => $args{headers} || {},
    );
}

# legacy_ajax_file_response(%args)
# Executes one `/ajax/<file>` compatibility route against a saved ajax file.
# Input: ajax file name plus normalized request query, body, headers, and remote address.
# Output: response array reference.
sub legacy_ajax_file_response {
    my ( $self, %args ) = @_;
    return $self->_no_editor_shell_or_standing if $self->_editor_disabled;
    my $ajax_file = $args{ajax_file} // '';
    my ( $params, $body_params ) = $self->_request_params(%args);
    my %request_params = ( %{$params}, %{$body_params}, file => $ajax_file );
    my %policy_params = %request_params;
    delete $policy_params{token};
    return _transient_url_forbidden_response() if !$self->_legacy_ajax_allowed( \%policy_params );
    return $self->_legacy_ajax_response(
        params       => \%request_params,
        remote_addr  => $args{remote_addr},
        headers      => $args{headers} || {},
    );
}

# skill_ajax_file_response(%args)
# Executes one `/ajax/<skill>/<file>` route against a layered skill-local ajax file.
# Input: skill name, ajax file name, and normalized request metadata; the
#       resolved skill layers provide the child process's environment files.
# Output: response array reference.
sub skill_ajax_file_response {
    my ( $self, %args ) = @_;
    return $self->_no_editor_shell_or_standing if $self->_editor_disabled;
    my $skill_name = $args{skill_name} // '';
    my $ajax_file  = $args{ajax_file}  // '';
    return [ 400, 'text/plain; charset=utf-8', "Invalid skill name\n" ] if $skill_name eq '';
    my %params = _parse_query( $args{query} || '' );
    my %body_params = _parse_query( $args{body} || '' );
    my $saved_ajax_path = $self->_skill_ajax_file_path( $skill_name, $ajax_file );
    my %request_params = (
        %params,
        %body_params,
        file => $saved_ajax_path ne '' ? $ajax_file : join( '/', $skill_name, $ajax_file ),
    );
    if ( !exists $request_params{type} && ( $args{default_type} || '' ) ne '' ) {
        $request_params{type} = $args{default_type};
    }
    my $dispatcher = $self->_skill_dispatcher;
    my $skill_spec = $dispatcher->resolve_route_segments( [ grep { $_ ne '' } split m{/+}, $skill_name ] );
    my $skill_layers = $skill_spec ? ( $skill_spec->{skill_layers} || [] ) : [];
    my %policy_params = %request_params;
    delete $policy_params{token};
    return _transient_url_forbidden_response() if !$self->_legacy_ajax_allowed( \%policy_params );
    return $self->_legacy_ajax_response(
        params          => \%request_params,
        saved_ajax_path => $saved_ajax_path,
        skill_layers    => $skill_layers,
    );
}

# prefixed_ajax_file_response(%args)
# Resolves one `/ajax/...` request by preferring the longest matching skill prefix
# and falling back to the normal nested saved-ajax file path when no skill-local
# handler exists.
# Input: ajax_path plus normalized request metadata.
# Output: response array reference.
sub prefixed_ajax_file_response {
    my ( $self, %args ) = @_;
    my $ajax_path = $args{ajax_path} // '';
    my @segments = grep { $_ ne '' } split m{/+}, $ajax_path;
    if ( my $spec = $self->_resolve_skill_route_spec(@segments) ) {
        my $ajax_file = join '/', @{ $spec->{route_segments} || [] };
        if ( $ajax_file ne '' ) {
            my $saved_ajax_path = $self->_skill_ajax_file_path( $spec->{skill_name}, $ajax_file );
            my $route_spec = $self->_skill_ajax_route_spec( $spec->{skill_name}, $ajax_file );
            return $self->skill_ajax_file_response(
                %args,
                default_type => $route_spec ? ( $route_spec->{type} || '' ) : '',
                skill_name   => $spec->{skill_name},
                ajax_file    => $ajax_file,
            ) if $saved_ajax_path ne '';
        }
    }
    return $self->legacy_ajax_file_response( %args, ajax_file => $ajax_path );
}

# status_response(%args)
# Executes the `/system/status` route.
# Input: normalized request arguments.
# Output: response array reference.
sub status_response {
    my ( $self, %args ) = @_;
    my $unchanged = 0;
    my $cached_body = $self->{_status_body_json_cache};
    my $payload = $self->_page_status_payload(
        \$unchanged,
        defined $cached_body ? 1 : 0,
    );
    my $body;
    if ( $unchanged && defined $cached_body ) {
        $body = $cached_body;
    }
    else {
        $body = json_encode($payload);
        $self->{_status_body_json_cache} = $body;
    }
    return [ 200, 'application/json; charset=utf-8', $body ];
}

# marked_js_response(%args)
# Serves the bundled jQuery asset used by saved bookmark pages.
# Input: normalized request arguments.
# Output: response array reference.
sub jquery_js_response {
    my ( $self, %args ) = @_;
    my $path = _bundled_public_asset_path( 'js', 'jquery-4.0.0.min.js' );
    open my $fh, '<:raw', $path or die "Unable to read $path: $!";
    local $/;
    my $content = <$fh>;
    close $fh or die "Unable to close $path: $!";
    return [ 200, 'application/javascript; charset=utf-8', $content ];
}

# websocket_js_response(%args)
# Serves the bundled D2WS bridge library (item 84): the reusable
# browser WebSocket client pages load to hold subscriptions
# without hand-rolling socket work.
# Input: normalized request arguments.
# Output: response array reference.
sub websocket_js_response {
    my ( $self, %args ) = @_;
    my $path = _bundled_public_asset_path( 'js', 'websocket.js' );
    open my $fh, '<:raw', $path or die "Unable to read $path: $!";
    local $/;
    my $content = <$fh>;
    close $fh or die "Unable to close $path: $!";
    return [ 200, 'application/javascript; charset=utf-8', $content ];
}

# _page_raw_instruction($page)
# Returns the page's stored raw instruction text, falling back to the
# canonical instruction when no raw text was recorded.
# Input: page document object.
# Output: instruction text string.
sub _page_raw_instruction {
    my ($page) = @_;
    my $raw = $page->{meta}{raw_instruction};
    return $raw ? $raw : $page->canonical_instruction;
}

# _file_is_readable($path)
# Reports whether the current process may read one path. Kept as its own
# helper so tests can model an unreadable file even when running as root.
# Input: file path string.
# Output: true when the path is readable.
sub _file_is_readable {
    my ($path) = @_;
    return -r $path;
}

# _bundled_public_asset_path($type, $file)
# Resolves one bundled public asset from the repo share tree during
# development or from the installed distribution share dir after install.
# Input: asset type directory plus file name.
# Output: absolute asset path string.
sub _bundled_public_asset_path {
    my ( $type, $file ) = @_;
    die 'asset type is required' if !defined $type || $type eq '';
    die 'asset file is required' if !defined $file || $file eq '';

    my $module_source = $MODULE_SOURCE_PATH ? $MODULE_SOURCE_PATH : File::Spec->rel2abs( __FILE__, $ORIG_CWD );
    my $module_dir    = dirname($module_source);
    my @candidates;

    for my $levels_up ( 4 .. 7 ) {
        push @candidates, File::Spec->catfile(
            File::Spec->rel2abs(
                File::Spec->catdir(
                    $module_dir,
                    ( File::Spec->updir ) x $levels_up,
                    'share',
                    'public',
                    $type,
                )
            ),
            $file,
        );
    }

    my $dist_root = eval { dist_dir('Developer-Dashboard') };
    if ( defined $dist_root && $dist_root ne '' ) {
        push @candidates, File::Spec->catfile( $dist_root, 'public', $type, $file );
    }

    my $module_path = $INC{'Developer/Dashboard/Web/App.pm'} || __FILE__;
    my $module_root = File::Spec->rel2abs(
        File::Spec->catdir(
            dirname($module_path),
            File::Spec->updir,
            File::Spec->updir,
            File::Spec->updir,
            File::Spec->updir,
        ),
        $ORIG_CWD,
    );
    push @candidates, File::Spec->catfile( $module_root, 'auto', 'share', 'dist', 'Developer-Dashboard', 'public', $type, $file );
    push @candidates, File::Spec->catfile( $module_root, 'auto', 'Developer', 'Dashboard', 'public', $type, $file );

    my %seen;
    for my $candidate (@candidates) {
        next if $seen{$candidate}++;
        return $candidate if -f $candidate;
    }

    die "Unable to find bundled public asset $type/$file";
}

# marked_js_response(%args)
# Serves the built-in marked shim asset.
# Input: normalized request arguments.
# Output: response array reference.
sub marked_js_response {
    my ( $self, %args ) = @_;
    return [ 200, 'application/javascript; charset=utf-8', "window.marked=window.marked||{parse:function(s){return s||'';}};\n" ];
}

# tiff_js_response(%args)
# Serves the built-in TIFF shim asset.
# Input: normalized request arguments.
# Output: response array reference.
sub tiff_js_response {
    my ( $self, %args ) = @_;
    return [ 200, 'application/javascript; charset=utf-8', "window.Tiff=window.Tiff||function(){};\n" ];
}

# favicon_response(%args)
# Serves the browser tab icon that every browser requests on its own for each
# page load, preferring a layered `others/favicon.ico` override over the icon
# bundled with the distribution.
# Input: normalized request arguments.
# Output: response array reference.
sub favicon_response {
    my ( $self, %args ) = @_;
    my $override = $self->_serve_static_file( 'others', 'favicon.ico' );
    return $override if $override->[0] == 200;
    my $bundled = _bundled_public_asset_path( 'others', 'favicon.ico' );
    return $self->_serve_static_file_at_path(
        'others',
        'favicon.ico',
        $bundled,
        '',
        [ dirname($bundled) ],
    );
}

# loading_image_response(%args)
# Serves the built-in loading image response.
# Input: normalized request arguments.
# Output: response array reference.
sub loading_image_response {
    my ( $self, %args ) = @_;
    return [ 200, 'image/webp', '' ];
}

# static_file_response(%args)
# Serves one static asset from the dashboard public tree.
# Input: asset type and file name.
# Output: response array reference.
sub static_file_response {
    my ( $self, %args ) = @_;
    if ( ( $args{type} || '' ) eq 'js' ) {
        my $file = $args{file} || '';
        return $self->jquery_js_response(%args) if $file eq 'jquery.js' || $file eq 'jquery-4.0.0.min.js';
        return $self->websocket_js_response(%args) if $file eq 'websocket.js';
    }
    return $self->_serve_static_file( $args{type}, $args{file} );
}

# prefixed_static_file_response(%args)
# Resolves one `/js/...`, `/css/...`, or `/others/...` request by preferring the
# longest matching skill prefix and falling back to the normal nested public
# asset path when no skill-local asset exists.
# Input: asset type, requested file path, and normalized request metadata.
# Output: response array reference.
sub prefixed_static_file_response {
    my ( $self, %args ) = @_;
    my $type = $args{type} || '';
    my $file = $args{file} // '';
    my @segments = grep { $_ ne '' } split m{/+}, $file;
    if ( my $spec = $self->_resolve_skill_route_spec(@segments) ) {
        my $skill_file = join '/', @{ $spec->{route_segments} || [] };
        if ( $skill_file ne '' ) {
            my $resolved = $self->_skill_static_file_path( $spec->{skill_name}, $type, $skill_file );
            my $route_spec = $self->_skill_route_spec( $type, $spec->{skill_name}, $skill_file );
            return $self->skill_static_file_response(
                %args,
                default_type => $route_spec ? ( $route_spec->{type} || '' ) : '',
                skill_name => $spec->{skill_name},
                file       => $skill_file,
            ) if $resolved ne '';
        }
    }
    return $self->static_file_response( %args, type => $type, file => $file );
}

# legacy_app_response(%args)
# Executes the saved `/app/<id>` render route and follows saved URL forwards.
# Input: saved app id plus normalized request query, body, headers, and remote address.
# Output: response array reference.
sub legacy_app_response {
    my ( $self, %args ) = @_;
    my ( $params, $body_params ) = $self->_request_params(%args);
    return $self->_legacy_app_response(
        id           => $args{id},
        method       => uc( $args{method} || 'GET' ),
        query_params => $params,
        body_params  => $body_params,
        raw_query    => $args{query},
        remote_addr  => $args{remote_addr},
        headers      => $args{headers} || {},
    );
}

# skill_route_response(%args)
# Executes routes provided by installed skills.
# Routes are namespaced under /skill/<repo-name>/<route>
# Input: skill_name and route, optional route_path and custom_route_path, query params, headers, and remote address.
# Output: response array reference.
sub skill_route_response {
    my ( $self, %args ) = @_;
    my $skill_name = $args{skill_name} // '';
    my $route = $args{route} // '';
    
    return [ 400, 'text/plain; charset=utf-8', "Invalid skill name\n" ] if (!defined $skill_name || $skill_name eq '');
    return [ 400, 'text/plain; charset=utf-8', "Invalid skill route\n" ] if $route eq '';

    my $dispatcher = Developer::Dashboard::SkillDispatcher->new( paths => $self->{pages} ? $self->{pages}{paths} : undef );
    my ( $query_params, $body_params ) = $self->_request_params(%args);
    # The raw query, markers stripped before parsing, exactly as
    # an internal bookmark: parsed first, a semicolon marker is
    # already swallowed into a value or swallowing its pair.
    $query_params = { _parse_query( _strip_editor_markers( $args{query} ) ) }
      if defined $args{query} && $args{query} ne '';
    return $dispatcher->route_response(
        app               => $self,
        body_params       => $body_params,
        custom_route_path => $args{custom_route_path},
        headers           => $args{headers} || {},
        path              => $args{path} || '',
        query_params      => $query_params,
        remote_addr       => $args{remote_addr},
        route             => $route,
        route_path        => $args{route_path},
        skill_name        => $skill_name,
    );
}

# skill_static_file_response(%args)
# Serves one `/js/<skill>/...`, `/css/<skill>/...`, or `/others/<skill>/...` request from layered skill dashboards/public assets.
# Input: skill name, asset type, file path, and normalized request metadata.
# Output: response array reference.
sub skill_static_file_response {
    my ( $self, %args ) = @_;
    my $skill_name = $args{skill_name} // '';
    my $type       = $args{type}       || '';
    my $file       = $args{file}       // '';
    return [ 400, 'text/plain; charset=utf-8', "Invalid skill name\n" ] if $skill_name eq '';
    my $skill_file = $self->_skill_static_file_path( $skill_name, $type, $file );
    return $self->_serve_static_file_at_path(
        $type, $file, $skill_file,
        $args{default_type} || '',
        [ $self->_skill_dispatcher->skill_static_roots( $skill_name, $type ) ],
    ) if $skill_file ne '';
    return $self->_serve_static_file( $type, join( '/', $skill_name, $file ) );
}

# transient_action_response(%args)
# Executes the transient `/action` route for encoded or token-backed actions.
# Input: normalized request path, query, body, headers, and remote address.
# Output: response array reference.
sub transient_action_response {
    my ( $self, %args ) = @_;
    return $self->_no_editor_shell_or_standing if $self->_editor_disabled;
    my ( $params, $body_params ) = $self->_request_params(%args);
    my $headers = $args{headers} || {};
    my $path = $args{path} || '/action';
    if ( defined $params->{atoken} && length $params->{atoken} ) { my $atoken = $params->{atoken};
        return _transient_url_forbidden_response() if !_transient_url_tokens_allowed();
        return $self->_encoded_action_response(
            token  => $atoken,
            params => { %{$params}, %{$body_params} },
        );
    }

    my $token = exists $params->{token} ? $params->{token} : ( $body_params->{token} // '' );
    return _transient_url_forbidden_response() if $token ne '' && !_transient_url_tokens_allowed();
    # Issue 863: an empty or absent token names no transient
    # page at all. Loading it died inside PageDocument on an
    # empty instruction and surfaced as a 500; the road refuses
    # in words instead, a clean 400 beside the standing
    # transient answers, before any page is loaded.
    return [
        400,
        'text/plain; charset=utf-8',
        "Missing action token: POST /action needs a token naming the transient page.\n",
      ]
      if $token eq '';
    my $id   = exists $params->{id} ? $params->{id} : ( $body_params->{id} // '' );
    my $page = $self->{pages}->load_transient_page($token);
    $page = $self->_page_with_runtime_state(
        $page,
        query_params => $params,
        body_params  => $body_params,
        path         => $path,
        remote_addr  => $args{remote_addr},
        headers      => $headers,
    );
    return $self->_action_response(
        id     => $id,
        page   => $page,
        source => 'transient',
        params => { %{$params}, %{$body_params} },
    );
}

# page_source_response(%args)
# Executes the saved-page source route.
# Input: saved page id plus normalized request query, body, headers, and remote address.
# Output: response array reference.
sub page_source_response {
    my ( $self, %args ) = @_;
    return $self->_no_editor_shell_or_standing if $self->_editor_disabled;
    my ( $params, $body_params ) = $self->_request_params(%args);
    my $page = $self->_load_editable_named_page( $args{id} );
    return [ 404, 'text/plain; charset=utf-8', "Not found\n" ] if !$page;
    $page->{meta}{raw_instruction} = _page_raw_instruction($page);
    $page = $self->_page_with_runtime_state(
        $page,
        query_params => $params,
        body_params  => $body_params,
        path         => $args{path} ? $args{path} : '/app/' . $args{id} . '/source',
        remote_addr  => $args{remote_addr},
        headers      => $args{headers} || {},
    );
    # Issue 658: the named source route governs, whatever mode
    # or marker rides beside it, and it prepares nothing: the
    # raw text forced non-empty above is the whole answer, so
    # no CODE and no template runs on the way to it.
    return [ 200, 'text/plain; charset=utf-8', $page->{meta}{raw_instruction} ];
}

# _autosave_ack_response($saved, $id)
# Issue 612 structured acknowledgement: an autosave is a save,
# never a page execution. The server answers only what it stored,
# in JSON, so no editor-shaped 200 can mark an unstored edit
# saved and no CODE side effect runs on a blur.
# Input: saved boolean, page id. Output: response array reference.
sub _utf8_bytes {
    my ($text) = @_;
    return '' if !defined $text;
    return utf8::is_utf8($text) ? encode( 'UTF-8', $text ) : $text;
}

# _utf8_text($text)
# Decoded text for display: UTF-8 bytes decoded once, flagged
# text and undecodable bytes left as they stand. Display only;
# lookup ids stay the bytes on disk (issue 659).
sub _utf8_text {
    my ($text) = @_;
    return $text if !defined $text || utf8::is_utf8($text);
    my $decoded = eval { decode( 'UTF-8', $text, FB_CROAK | LEAVE_SRC ) };
    return defined $decoded ? $decoded : $text;
}

# Issue 627, autosave ordering. The served editor - its script
# and its form alike - carries one dd_ordering field:
# v1:<base>:<editor>:<started>:<carrier>. Base is the revision
# of the page bytes the editor was served or last acked, or
# 'absent'; editor is one token per served editor; started and
# carrier are that editor's own sequence. Ordering is not auth:
# the check sits in the save path after authorisation, the field
# is in every param-strip list beside the other editor markers,
# and a post carrying no field at all is the legacy road, saving
# whole and advancing the revision by moving the page itself.
# The words a conflict is refused in, plain wherever they land:
# what happened, and the way out, never a code alone.
my $ORDERING_CONFLICT_WORDS =
  'This page has changed since you loaded it, so this edit was not saved. '
  . 'Reload the page to see the newer version, then make your edit again.';

# _editor_ordering($body_params)
# The ordering one carrier carries, judged whole or not at all:
# a field present but malformed is a refusal, never a quiet fall
# into the legacy road, and a missing value never reads as zero
# in a numeric compare.
# Input: body parameter hash.
# Output: undef for the legacy road, 'malformed', or a hash of
# base, editor, started and carrier.
sub _editor_ordering {
    my ( $self, $body_params ) = @_;
    return if !exists $body_params->{dd_ordering};
    my $value = $body_params->{dd_ordering} // '';
    $value = $value->[-1] // '' if ref($value) eq 'ARRAY';
    return 'malformed'
      if $value !~ /\Av1:(absent|[0-9a-f]{64}):([0-9a-f]{16,64}):([0-9]{1,15}):([0-9]{1,9})\z/;
    return { base => $1, editor => $2, started => $3 + 0, carrier => $4 + 0 };
}

# _ordering_conflict_response($autosave)
# Exactly 409, plain words, no saved acknowledgement: JSON with
# the conflict named where the script stands to show it, the same
# words as the page itself where a form navigation lands here.
# Input: autosave boolean. Output: response array reference.
sub _ordering_conflict_response {
    my ( $self, $autosave ) = @_;
    return [ 409, 'application/json; charset=utf-8',
        json_encode( { saved => 0, conflict => 1, error => $ORDERING_CONFLICT_WORDS } ) ]
      if $autosave;
    return [ 409, 'text/plain; charset=utf-8', $ORDERING_CONFLICT_WORDS . "\n" ];
}

# _form_ordering_conflict_response(%args)
# Issue 627 at the 651 seam: a form ordering refusal is a
# refusal like every other, so it answers the refused editor
# standing at 409, conflict in plain words, stale text whole
# and unsaved, no token - carrying the ordering refused, so
# posting it back whole is refused again. A malformed field
# was never a served editor and keeps the plain refusal.
# Input: page, instruction, body_params, route and request.
# Output: editor response, or undef for the plain refusal.
sub _form_ordering_conflict_response {
    my ( $self, %args ) = @_;
    my $body_params = delete $args{body_params} || {};
    return if !ref( $self->_editor_ordering($body_params) );
    my $value = $body_params->{dd_ordering} // '';
    $value = $value->[-1] // '' if ref($value) eq 'ARRAY';
    return $self->_refused_save_editor_response(
        %args,
        status   => 409,
        words    => $ORDERING_CONFLICT_WORDS,
        ordering => $value,
    );
}

# Issue 725: an entry the editor never loaded is never saved
# over. The destination is judged on the disk at save time, by
# the validated BOOKMARK target alone, at the one funnel both
# editor callers save through - route, mode, carrier and typed
# text never decide it, so the root door, a rename onto the
# entry, inert autosave, Play and a carrier carrying the
# standing revision all meet the same judgement. Standing is
# a leaf on the disk, never a successful load and never a
# regular file alone: raw, corrupt, empty, binary and
# unreadable entries all stand, a FIFO, socket or device leaf
# stands exactly as they do, and a corrupt skill file stands
# where every loader fails. A non-regular leaf is judged by
# lstat alone, never opened - opening a FIFO would block - and
# never renamed over. A saved page that loads is editable and
# saves whole, skill behind it or none; a skill file standing
# with no saved page over it is never shadowed, direct or
# through its bookmarks/ alias. meta.codes, meta.head and
# meta.icon are bookmark data, never written by the editor by
# name, whatever they hold or whether they stand, in any case
# spelling, so a case-insensitive disk is never a way in.
# A symlink or directory leaf keeps the write road's own exact
# 400 (698: no page stands under a directory), and an
# id validation refuses keeps its own refusal: this judgement
# answers only where the disk itself is the cause. No backup,
# history or staging copy is made - nothing is written at all.
# The pre-check stands outside the per-page ordering lock, so a
# carrier save is base-caught there and a legacy save racing a
# file landing in the same instant is the named limit.
my $UNEDITABLE_ENTRY_WORDS =
  'An entry already stands at this bookmark address that the editor cannot edit, '
  . 'so nothing was saved or changed. Your edit stands below - choose another '
  . 'BOOKMARK, or change or remove the entry on disk first.';
my $SKILL_ENTRY_WORDS =
  'A skill page already stands at this bookmark address and the editor cannot edit '
  . 'it here, so nothing was saved or changed. Your edit stands below - choose '
  . 'another BOOKMARK.';
my $META_ENTRY_WORDS =
  'This bookmark name is reserved for dashboard data the editor cannot edit: an '
  . 'entry standing under it, or none, is never written by the editor, and '
  . 'nothing was saved or changed. Your edit stands below - choose another BOOKMARK.';

# _skill_file_standing($id)
# Whether a skill dashboard file stands for one id, direct or
# through its bookmarks/ alias in its place only, judged by the
# dispatcher's own location face so corrupt content stands
# exactly as valid content does. Route lookup errors propagate so
# a broken dispatcher cannot turn a standing skill file into a
# saveable missing destination.
# Input: canonical page id. Output: boolean.
sub _skill_file_standing {
    my ( $self, $id ) = @_;
    my @ids = ($id);
    my @segments = grep { $_ ne '' } split m{/+}, $id;
    my $spec = $self->_resolve_skill_route_spec(@segments);
    my @route = $spec ? @{ $spec->{route_segments} || [] } : ();
    if ( $spec && @route > 1 && $route[0] eq 'bookmarks' ) {
        push @ids, join '/', $spec->{skill_name}, @route[ 1 .. $#route ];
    }
    for my $candidate (@ids) {
        my @parts = grep { $_ ne '' } split m{/+}, $candidate;
        next if !@parts;
        my $route_spec = $self->_resolve_skill_route_spec(@parts);
        next if !$route_spec || !@{ $route_spec->{skill_layers} || [] };
        my @route_segments = @{ $route_spec->{route_segments} || [] };
        my $route_id = @route_segments ? join( '/', @route_segments ) : 'index';
        my ($file) =
            $self->_skill_dispatcher->_page_location( $route_spec->{skill_name}, $route_id );
        return 1 if defined $file;
    }
    return 0;
}

# _uneditable_destination_words($id)
# The 725 disk judgement for one destination, or undef where
# the editor may write: a genuinely missing address, a saved
# page that loads, a symlink leaf or an invalid id, the last
# two keeping the refusals the write road already earns them.
# Input: destination id, any spelling. Output: words or undef.
sub _uneditable_destination_words {
    my ( $self, $id ) = @_;
    return if !defined $id || $id eq '' || !$self->{pages};
    my $canonical = $self->{pages}->can('canonical_page_id')
      ? eval { $self->{pages}->canonical_page_id($id) }
      : undef;
    return if !defined $canonical || $canonical eq '';
    my ($basename) = $canonical =~ m{([^/]+)\z};
    return $META_ENTRY_WORDS
      if defined $basename && lc($basename) =~ /\Ameta\.(?:codes|head|icon)\z/;
    # The candidates in lookup order, judged leaf by leaf: the
    # first regular file is the saved page _existing_page_file
    # would answer, and nothing behind it is judged, so a page
    # that loads saves whole whatever a later layer holds. A
    # leaf standing before it, or with no regular file at all,
    # that is neither symlink nor directory - a FIFO, a socket,
    # a device - is an entry the editor never loaded, refused
    # in the same words on lstat alone: it is never opened, so
    # a FIFO cannot block the judgement, and never renamed
    # over. Symlink and directory leaves are passed over here;
    # edit reads still identify an uneditable fallback, while the
    # save path leaves an invalid first write target to PageStore
    # for its exact 400.
    my @candidates = $self->{pages}->can('_page_file_candidates')
      ? eval { $self->{pages}->_page_file_candidates($canonical) }
      : ();
    my $file;
    if (@candidates) {
        for my $candidate (@candidates) {
            my $leaf = $candidate->{file};
            next if !defined $leaf;
            if ( -f $leaf ) { $file = $leaf; last; }
            my @leaf_stat = lstat $leaf;
            next if !@leaf_stat;
            my $type = $leaf_stat[2] & 0170000;
            next if -l $leaf || $type == 0120000 || $type == 0040000;
            return $UNEDITABLE_ENTRY_WORDS;
        }
    }
    else {
        $file = $self->{pages}->can('_existing_page_file')
          ? eval { $self->{pages}->_existing_page_file($canonical) }
          : undef;
    }
    if ( defined $file ) {
        return if -l $file;
        return if eval { $self->{pages}->load_saved_page($canonical); 1 };
        return $UNEDITABLE_ENTRY_WORDS;
    }
    return $SKILL_ENTRY_WORDS if $self->_skill_file_standing($canonical);
    return;
}

# _uneditable_entry_response($id, $words)
# Issue 725 on the edit road: the truth, standing and
# uneditable, with no instruction form, no blank template and
# no carrier minted over the standing bytes - a saveable blank
# here was the key to the destruction. The address named is
# the canonical browser href alone, never a filesystem path.
# Input: requested id and the judgement words.
# Output: 409 HTML response.
sub _uneditable_entry_response {
    my ( $self, $id, $words ) = @_;
    my $href = $self->_saved_page_href($id);
    my $address = $href ne '' ? '<p><code>' . _escape_html($href) . '</code></p>' : '';
    my $body = '<!DOCTYPE html>' . "\n"
      . '<html lang="en"><head><meta charset="utf-8">'
      . '<meta name="viewport" content="width=device-width, initial-scale=1">'
      . '<title>Developer Dashboard</title><style>'
      . 'body { margin: 0; font-family: Arial, Helvetica, sans-serif; background: #eef1f4; color: #1c2733; }'
      . 'main { max-width: 720px; margin: 48px auto; padding: 24px; background: #ffffff;'
      . ' border: 1px solid #c9d2dc; border-radius: 8px; box-sizing: border-box; }'
      . 'h1 { font-size: 20px; margin: 0 0 12px; } p { line-height: 1.5; }'
      . '</style></head><body><main>'
      . '<h1>This entry cannot be edited here</h1>'
      . $address
      . '<p>' . _escape_html($words) . '</p>'
      . '<p>No editor is offered for this address, so nothing typed here can '
      . 'replace what stands on disk. <a href="/?new_page=1">Start a new page</a> instead.</p>'
      . '</main></body></html>' . "\n";
    return [ 409, 'text/html; charset=utf-8', $body ];
}

# _invalid_write_target($id)
# Whether the first page candidate, the actual write target, or
# an existing ancestor makes PageStore refuse the path with 400.
# Perl on Windows can report a symlink through -l while lstat's
# mode bits do not carry the POSIX S_IFLNK value, so both signals
# are checked before deciding to preserve PageStore's 400. A
# store without candidate lookup supplies the target through its
# public page_file method.
# Input: requested page id. Output: true for an invalid write target.
sub _invalid_write_target {
    my ( $self, $id ) = @_;
    return 0 if !defined $id || $id eq '' || !$self->{pages};
    my $canonical = $self->{pages}->can('canonical_page_id')
      ? eval { $self->{pages}->canonical_page_id($id) }
      : undef;
    return 0 if !defined $canonical || $canonical eq '';
    my $target;
    if ( $self->{pages}->can('_page_file_candidates') ) {
        my @candidates = $self->{pages}->_page_file_candidates($canonical);
        return 0 if !@candidates || !defined $candidates[0]{file};
        my $root = $candidates[0]{root};
        if ( defined $root && $root ne '' ) {
            my $ancestor = $root;
            my @components = File::Spec->splitdir(
                File::Spec->abs2rel( $candidates[0]{file}, $root ) );
            pop @components;
            for my $component (@components) {
                $ancestor = File::Spec->catdir( $ancestor, $component );
                return 1 if ( -e $ancestor || -l $ancestor )
                  && ( -l $ancestor || !-d $ancestor );
            }
        }
        $target = $candidates[0]{file};
    }
    elsif ( $self->{pages}->can('page_file') ) {
        $target = $self->{pages}->page_file($canonical);
    }
    return 0 if !defined $target;
    my @target_stat = lstat $target;
    return 0 if !@target_stat;
    my $target_type = $target_stat[2] & 0170000;
    return -l $target
      || $target_type == 0120000
      || $target_type == 0040000 ? 1 : 0;
}

# _save_editor_page($page, $body_params)
# One save through the ordered road where the store carries it,
# the standing save where a store does not. Dies as the standing
# save dies, so each door keeps its own error answer whole.
# Input: page document, body parameter hash.
# Output: (1, revision or undef) saved, (0, undef) conflict,
# (0, undef, words) an uneditable destination (issue 725).
# The revision rides back only where the carrier carried
# ordering, so the legacy acknowledgement stands byte for byte.
sub _save_editor_page {
    my ( $self, $page, $body_params ) = @_;
    # Issue 725: the disk is judged before ordering, because a
    # carrier carrying the standing revision itself passes
    # ordering clean and only this judgement refuses it.
    my $uneditable = $self->_uneditable_destination_words( $page->id );
    return ( 0, undef, $uneditable )
      if defined $uneditable && !$self->_invalid_write_target( $page->id );
    my $ordering = $self->_editor_ordering($body_params);
    return ( 0, undef ) if defined $ordering && !ref($ordering);
    if ( $self->{pages}->can('save_page_with_ordering') ) {
        my ( $saved, $revision ) = $self->{pages}->save_page_with_ordering( $page, $ordering );
        return ( $saved, $ordering ? $revision : undef );
    }
    $self->{pages}->save_page($page);
    return ( 1, undef );
}

my $_editor_token_seq = 0;

# _ordering_field_html($page)
# The hidden field the served form carries, script or none: the
# revision standing for the page it names, or absent, one fresh
# editor token, and the sequence at its start. The script takes
# the sequence over from here; a no-script Save posts it as
# served and is judged by its base alone.
# Input: page document. Output: hidden input HTML.
sub _ordering_field_html {
    my ( $self, $page ) = @_;
    # A refused editor keeps the refused carrier's base alone,
    # under a fresh editor token below: keeping the old token
    # would let its script sequence a new press after the very
    # save that refused it (the own-carrier road), and reading
    # the disk would hand stale text a fresh standing. A base
    # still standing saves whole, so a correction over a disk
    # nobody moved is never a brick; a moved disk refuses 409
    # until the page is reloaded.
    my $refused = $page->{meta}{refused_ordering};
    my $base;
    $base = $1
      if defined $refused
      && $refused =~ /\Av1:(absent|[0-9a-f]{64}):[0-9a-f]{16,64}:[0-9]{1,15}:[0-9]{1,9}\z/;
    if ( !defined $base ) {
        $base = 'absent';
        my $id = eval { $page->id };
        if ( defined $id && $id ne '' && $self->{pages}->can('saved_page_revision') ) {
            my $revision = eval { $self->{pages}->saved_page_revision($id) };
            $base = $revision if defined $revision;
        }
    }
    my $editor = substr(
        sha256_hex( join ':', Time::HiRes::time(), $$, rand(), ++$_editor_token_seq ),
        0, 32 );
    my $started = int( Time::HiRes::time() * 1000 );
    return '<input type="hidden" name="dd_ordering" id="dd-ordering" value="'
      . "v1:$base:$editor:$started:0" . '">';
}

sub _autosave_ack_response {
    my ( $self, $status, $id, $error, $revision ) = @_;
    # Ryan ruling 18 Dec 2026: the same-origin acknowledgement
    # is trusted, shape and destination validation only on the
    # client. No token, no pool, no refill: spoofing and binding
    # are a separate security ticket, never a mechanism whose
    # own guards can brick or duplicate a save.
    # The ack names the page as stored, never the spelling typed:
    # //dbl and /app//dmid normalise to the one file on disk and
    # the href always said so, but a raw id beside it was an
    # empty segment the client guard rightly refused - Save
    # failed over a stored disk, re-alerted on every blur. One
    # normalisation, the server's, for id and destination alike.
    # Issue 661: that normalisation is the store's own, so an NFD
    # BOOKMARK stored NFC is acked NFC in the id and in the href
    # bytes alike, never at a destination no file stands under.
    # A store that cannot name it - a stand-in in a test, or an id
    # its validation refuses after the fact - keeps the route
    # normalisation this always used.
    if ( defined $id && $id ne '' ) {
        my $stored = $self->{pages} && $self->{pages}->can('canonical_page_id')
          ? eval { $self->{pages}->canonical_page_id($id) }
          : undef;
        $id = defined $stored && $stored ne '' ? $stored : $self->_normalized_saved_page_id($id);
    }
    return [ $status, 'application/json; charset=utf-8',
        json_encode( { saved => $status == 200 ? 1 : 0,
            ( defined $id && $id ne '' ? ( id => _utf8_text($id), play_url => $self->_saved_page_href($id) ) : () ),
            ( $error ? ( error => $error ) : () ),
            ( $revision ? ( revision => $revision ) : () ) } ) ];
}

# page_edit_post_response(%args)
# Executes the saved-page editor POST route.
# Input: saved page id plus normalized request path, query, body, headers, and remote address.
# Output: response array reference.
sub page_edit_post_response {
    my ( $self, %args ) = @_;
    my ( $params, $body_params ) = $self->_request_params(%args);
    my $instruction = exists $body_params->{instruction} ? $body_params->{instruction} : $params->{instruction};
    # Issue 658 ordering, whole: beside an instruction the mode
    # is judged first, before no-editor, before the page is
    # loaded, saved, refused read-only or prepared, the
    # autosave and the marked dd_play save included, so an
    # invalid, contradicted or differing duplicate mode is 400
    # and stores and runs nothing. An accepted mode under
    # no-editor is 403, the read-only skill 409s below being
    # editor-enabled only. A lone render beside the instruction
    # is Play and stands; a render contradicted by an edit is
    # bad whole. No instruction is the named editor itself,
    # no-editor judging it first as it always has.
    my ( $mode, $bad_mode ) =
      defined $instruction ? page_request_mode( $params, $body_params ) : ( undef, 0 );
    return _invalid_mode_response() if $bad_mode;
    return $self->_no_editor_shell_or_standing if $self->_editor_disabled;
    return $self->_autosave_ack_response( 400, undef, 'instruction missing' )
      if ( $body_params->{dd_autosave} // '' ) eq '1' && !defined $instruction;
    if ( defined $instruction ) {
        $mode ||= 'edit';
        my $existing_page = $self->_load_editable_named_page( $args{id} );
        my $page = _instruction_page_or_undef($instruction);
        if ( !$page ) {
            return _invalid_instruction_response()
              if ( $body_params->{dd_autosave} // '' ) eq '1';
            return $self->_refused_save_editor_response(
                instruction => $instruction,
                words       => _invalid_instruction_words(),
                route_id    => $args{id},
                path        => $args{path},
                remote_addr => $args{remote_addr},
                headers     => $args{headers},
                body_params => $body_params,
            );
        }
        $page->{meta}{raw_instruction} = $instruction;
        # Issue 864, D3: the route id is the save destination. A
        # posted instruction whose BOOKMARK names a different id
        # never creates or writes that other page; the content
        # lands under the route id, as the skill branch below
        # already forces. A route with no id keeps the posted id,
        # as before.
        if ( defined $args{id} && $args{id} ne '' ) {
            # The route id arrives as PATH_INFO bytes; the
            # document's own id is the decoded character form
            # the store files pages under. Force the decoded
            # route id, so a non-ASCII page created from its
            # own served editor lands at its own address
            # (t/1251 regression in the 864 proof report),
            # while a genuinely different posted id still
            # never becomes the destination. PR 879
            # CodeRabbit round item (d) proposed the file's
            # _utf8_text convention here; it does not fit
            # this seat - the served road delivers the id
            # as a flagged string of UTF-8 byte characters,
            # which _utf8_text returns unchanged, and the
            # save then misses the decoded id (t/1305 tests
            # 24 and 26, probed 2 Jan 2027). The decode
            # below is the form that handles every road.
            my $route_id = $args{id};
            my $decoded  = eval { decode( 'UTF-8', $route_id, FB_CROAK | LEAVE_SRC ) };
            $page->{id} = defined $decoded ? $decoded : $route_id;
        }
        $page->{id} = $args{id} if !defined $page->{id} || $page->{id} eq '';
        my $source_kind = 'saved';
        if ( $existing_page && ( $existing_page->{meta}{source_kind} || '' ) eq 'skill' ) {
            # A non-regular saved leaf cannot load as a bookmark,
            # so a skill page may stand behind it. Judge the disk
            # before the skill Save/Play branch renders the fallback.
            my $standing = $self->_uneditable_destination_words( $args{id} );
            if ( defined $standing && $standing eq $UNEDITABLE_ENTRY_WORDS
                && !$self->_invalid_write_target( $args{id} ) )
            {
                return $self->_autosave_ack_response( 409, undef, $standing )
                  if ( $body_params->{dd_autosave} // '' ) eq '1';
                return $self->_refused_save_editor_response(
                    page        => $page,
                    instruction => $instruction,
                    status      => 409,
                    source_kind => 'skill',
                    words       => $standing,
                    route_id    => $args{id},
                    path        => $args{path},
                    remote_addr => $args{remote_addr},
                    headers     => $args{headers},
                    body_params => $body_params,
                );
            }
        }
        if ( $existing_page && ( $existing_page->{meta}{source_kind} || '' ) eq 'skill' ) {
            $source_kind = 'skill';
            $page->{id} = $args{id};
            $page->{meta}{source_kind} = 'skill';
            # An autosave must never be acknowledged for a skill
            # page nothing was stored for: refuse plainly, so the
            # page shows the failure and Play posts the typed
            # instruction itself instead of rendering stale.
            return [ 409, 'text/plain; charset=utf-8', "Skill pages are read only, not saved\n" ]
              if ( $body_params->{dd_autosave} // '' ) eq '1';
            # Issue 651: an explicit Save is a form save like any
            # other - refused into the editor standing at the 409
            # it earned, typed whole on the skill routes, never a
            # plain line over the only copy. Play still renders
            # in memory below. Issue 658: the gate is the judged
            # $mode above, no-mode default, identical duplicates
            # and query/body agreement included, never a raw
            # mode re-read; every bad mode already 400ed first
            # and no-editor 403ed before this seat.
            return $self->_refused_save_editor_response(
                page        => $page,
                instruction => $instruction,
                status      => 409,
                source_kind => 'skill',
                words       => 'Skill pages are read only, not saved: nothing was saved. '
                  . 'Your edit stands below - Play renders it in memory.',
                route_id    => $args{id},
                path        => $args{path},
                remote_addr => $args{remote_addr},
                headers     => $args{headers},
                body_params => $body_params,
              )
              if $mode eq 'edit';
            $self->_decorate_skill_page_routes($page);
            if ( $mode eq 'render' ) {
                # Play renders the user's typed, unsaved skill
                # content in memory. Its source door must keep
                # the prior editor route: /source reads disk
                # and would show different content.
                $page->{meta}{in_memory_skill_render} = 1;
                $page->{meta}{source_route} = $page->{meta}{edit_route};
            }
        }
        my $revision;
        if ( $source_kind ne 'skill' ) {
            $page->{meta}{source_kind} = 'saved';
            my @outcome = eval { $self->_save_editor_page( $page, $body_params ) };
            if ( !@outcome ) {
                my $invalid = $self->_saved_page_error_response($@);
                die $@ if !$invalid;
                return $invalid if ( $body_params->{dd_autosave} // '' ) eq '1';
                return $self->_refused_save_editor_response(
                    page        => $page,
                    instruction => $instruction,
                    words       => _invalid_page_id_words(),
                    route_id    => $args{id},
                    path        => $args{path},
                    remote_addr => $args{remote_addr},
                    headers     => $args{headers},
                    body_params => $body_params,
                );
            }
            if ( !$outcome[0] && defined $outcome[2] ) {
                return $self->_autosave_ack_response( 409, undef, $outcome[2] )
                  if ( $body_params->{dd_autosave} // '' ) eq '1';
                return $self->_refused_save_editor_response(
                    page        => $page,
                    instruction => $instruction,
                    status      => 409,
                    words       => $outcome[2],
                    route_id    => $args{id},
                    path        => $args{path},
                    remote_addr => $args{remote_addr},
                    headers     => $args{headers},
                    body_params => $body_params,
                );
            }
            if ( !$outcome[0] ) {
                return $self->_ordering_conflict_response(1)
                  if ( $body_params->{dd_autosave} // '' ) eq '1';
                my $refused = $self->_form_ordering_conflict_response(
                    page        => $page,
                    instruction => $instruction,
                    body_params => $body_params,
                    route_id    => $args{id},
                    path        => $args{path},
                    remote_addr => $args{remote_addr},
                    headers     => $args{headers},
                );
                return $refused || $self->_ordering_conflict_response(0);
            }
            $revision = $outcome[1];
        }
        return $self->_autosave_ack_response( 200, $page->id, undef, $revision )
          if ( $body_params->{dd_autosave} // '' ) eq '1';
        # Issue 651, gated on the judged $mode above (issue 658:
        # a raw mode re-read never stands): a direct Play rename
        # lands where the page
        # was written, never rendering the new content at the
        # old URL. The destination is the ack's own - the stored
        # id normalised by the server and percent-encoded segment
        # by segment, so a space or hash id stands whole - with
        # the render marker the blur road navigates with, so a
        # nested id ending in an editor shape still renders. The
        # redirect stands before any preparation, so CODE runs
        # once, on the GET that lands, never once here and again
        # there. Only a rename redirects: an ordinary Play, a
        # skill in-memory render and a Save answer exactly as
        # they did, parameters and all.
        if ( $mode eq 'render' && $source_kind eq 'saved'
            && $self->_normalized_saved_page_id( $page->id // '' )
              ne $self->_normalized_saved_page_id( $args{id} // '' ) )
        {
            my $redirect = $self->_saved_render_redirect_response( $page->id );
            return $redirect if $redirect;
        }
        my $request_path = $args{path} ? $args{path} : '/app/' . $args{id} . '/edit';
        $request_path = '/app/' . $args{id} if $mode eq 'render' && $source_kind eq 'skill';
        $page = $self->_page_with_runtime_state(
            $page,
            query_params => $params,
            body_params  => $body_params,
            path         => $request_path,
            remote_addr  => $args{remote_addr},
            headers      => $args{headers} || {},
        );
        # Issue 658: Play renders the typed page once; answered
        # in edit or source the same handler is a save, never an
        # execution.
        $page = $self->{runtime}->prepare_page(
            page            => $page,
            source          => $source_kind,
            runtime_context => { params => { %{$params}, %{$body_params} } },
          )
          if $mode eq 'render';
        return $self->_page_response( $page, $mode );
    }
    return $self->page_edit_response(%args);
}

# page_edit_response(%args)
# Executes the saved-page editor GET route.
# Input: saved page id plus normalized request query, body, headers, and remote address.
# Output: response array reference.
sub page_edit_response {
    my ( $self, %args ) = @_;
    return $self->_no_editor_shell_or_standing if $self->_editor_disabled;
    my ( $params, $body_params ) = $self->_request_params(%args);
    # Issue 725: reserved meta names are truthful whatever they
    # hold, parseable included, so they are judged before the
    # loaders; every other loaded page opens as it always has,
    # and only where nothing loaded does standing on disk - a
    # saved entry or a skill file, alias included - answer the
    # truth instead of a saveable blank.
    # An unreadable saved entry wins before a direct skill fallback
    # can be loaded for this address.
    my $judged = $self->_uneditable_destination_words( $args{id} );
    return $self->_uneditable_entry_response( $args{id}, $judged )
      if defined $judged
      && ( $judged eq $META_ENTRY_WORDS || $judged eq $UNEDITABLE_ENTRY_WORDS );
    my $page = $self->_load_editable_named_page( $args{id} );
    if ( !$page ) {
        return $self->_uneditable_entry_response( $args{id}, $judged ) if defined $judged;
        return $self->_missing_named_page_response( $args{id} );
    }
    $page->{meta}{raw_instruction} = _page_raw_instruction($page);
    $page = $self->_page_with_runtime_state(
        $page,
        query_params => $params,
        body_params  => $body_params,
        path         => $args{path} ? $args{path} : '/app/' . $args{id} . '/edit',
        remote_addr  => $args{remote_addr},
        headers      => $args{headers} || {},
    );
    # Issue 658: the named editor governs, whatever mode or
    # marker rides beside it, and it prepares nothing, so a
    # page whose CODE or template hangs still opens for the
    # edit that fixes it.
    return [ 200, 'text/html; charset=utf-8', $self->_edit_html($page) ];
}

# page_action_response(%args)
# Executes the saved-page named action route.
# Input: saved page id, action id, and normalized request query, body, headers, and remote address.
# Output: response array reference.
sub page_action_response {
    my ( $self, %args ) = @_;
    my ( $params, $body_params ) = $self->_request_params(%args);
    my $page = $self->_load_named_page( $args{id} );
    $page = $self->_page_with_runtime_state(
        $page,
        query_params => $params,
        body_params  => $body_params,
        path         => $args{path} ? $args{path} : '/app/' . $args{id} . '/action/' . $args{action_id},
        remote_addr  => $args{remote_addr},
        headers      => $args{headers} || {},
    );
    $page = $self->{runtime}->prepare_page(
        page            => $page,
        source          => $page->{meta}{source_kind} || 'saved',
        runtime_context => { params => { %{$params}, %{$body_params} } },
    );
    return $self->_action_response(
        id     => $args{action_id},
        page   => $page,
        source => $page->{meta}{source_kind} || 'saved',
        params => { %{$params}, %{$body_params} },
    );
}

# _blank_editor_response()
# Builds the default free-form bookmark editor response.
# Input: none.
# Output: response array reference.
sub _blank_editor_response {
    my ($self) = @_;
    return $self->_no_editor_shell_or_standing if $self->_editor_disabled;
    my $page = Developer::Dashboard::PageDocument->new(
        title       => 'Developer Dashboard',
        description => '',
        meta        => { source_kind => 'transient', source_format => 'legacy' },
    );
    my $request_ctx = $self->{_current_request_context} || {};
    $page->{meta}{request_context} = {
        host        => $request_ctx->{host} || '',
        path        => '/',
        remote_addr => $request_ctx->{remote_addr} || '',
        tier        => $request_ctx->{tier} || 'helper',
        username    => $request_ctx->{username} || '',
        role        => $request_ctx->{role} || '',
    };
    return [ 200, 'text/html; charset=utf-8', $self->_edit_html($page) ];
}

# _saved_page_exists($id)
# Checks whether one saved page id resolves in the effective bookmark lookup roots.
# Input: page id string.
# Output: boolean true when the saved page exists, otherwise false.
sub _saved_page_exists {
    my ( $self, $id ) = @_;
    return 0 if !defined $id || $id eq '';
    return eval { $self->{pages}->load_saved_page($id); 1 } ? 1 : 0;
}

# _saved_page_alias_unavailable($id)
# Checks whether the app alias is occupied by a saved entry or page provider,
# or rejected by the saved-page ID validator, so it cannot safely link to this
# skill document.
# Input: saved page id string.
# Output: scalar true when the alias is unavailable; list context also returns
#         whether a saved entry, rather than only a page provider, blocks Edit.
sub _saved_page_alias_unavailable {
    my ( $self, $id ) = @_;
    return wantarray ? ( 0, 0 ) : 0 if !defined $id || $id eq '';
    my $pages = $self->{pages};
    return wantarray ? ( 0, 0 ) : 0 if !$pages || !$pages->can('read_saved_entry');
    my $entry;
    my $read_ok = eval { $entry = $pages->read_saved_entry($id); 1 };
    if ( !$read_ok ) {
        my $error = $@;
        if ( defined $error && $error =~ /\AInvalid page (?:id|path)\b/ ) {
            $error =~ s/\s+\z//;
            warn "Saved page alias '$id' is unavailable; keeping the explicit skill route: $error\n";
            return wantarray ? ( 1, 1 ) : 1;
        }
        if ( !defined $error
            || $error !~ /\APage '\Q$id\E' not found(?: at .+ line \d+\.?)?\n?\z/ )
        {
            $error = "Could not read saved bookmark entry '$id'" if !defined $error || $error eq '';
            $error =~ s/\s+\z//;
            warn "Unable to inspect saved page alias '$id'; keeping the explicit skill route: $error\n";
            return wantarray ? ( 1, 1 ) : 1;
        }
    }
    my $resolver = $self->{resolver};
    if ( blessed($resolver) && $resolver->can('providers') ) {
        my $providers = $resolver->providers;
        my $saved_entry_blocks_edit = defined $entry ? 1 : 0;
        if ( ref($providers) ne 'ARRAY' ) {
            warn "Page resolver providers must return an array reference; keeping the explicit skill route\n";
            return wantarray ? ( 1, $saved_entry_blocks_edit ) : 1;
        }
        if ( grep { ref($_) eq 'HASH' && defined $_->{id} && $_->{id} eq $id } @{$providers} ) {
            return wantarray ? ( 1, $saved_entry_blocks_edit ) : 1;
        }
    }
    return wantarray ? ( defined $entry ? 1 : 0, defined $entry ? 1 : 0 ) : defined $entry ? 1 : 0;
}

# _named_page_exists($id)
# Issue 612: a page standing under an /app id, saved bookmark or
# smart-routed skill page alike - the same resolution the editor
# and source routes load through, so the render marker judges
# standing exactly as they do.
# Input: page id string.
# Output: boolean.
sub _named_page_exists {
    my ( $self, $id ) = @_;
    return 0 if !defined $id || $id eq '';
    # Standing is whatever the render route itself would resolve,
    # judged whole, never face by face: a provider or saved page,
    # a raw or internal saved bookmark (no editable document, so
    # the editor resolution alone answered a blank editor or a
    # 404 for a bookmark named edit or source), a skill page, and
    # a skill page through its bookmarks/ alias.
    return 1 if eval { $self->_load_named_page($id) };
    return 1 if defined eval { $self->{pages}->read_saved_entry($id) };
    return 1 if eval { $self->_load_skill_named_page($id) };
    # The alias in its place only: bookmarks leading the skill
    # route, exactly as route_response reads it. Stripped in any
    # position, a dashboard literally named bookmarks under a
    # folder claimed the edit page beside it and lost its own
    # editor and source to a 404.
    my @segments = grep { $_ ne '' } split m{/+}, $id;
    my $spec = eval { $self->_resolve_skill_route_spec(@segments) };
    my @route = $spec ? @{ $spec->{route_segments} || [] } : ();
    if ( $spec && @route > 1 && $route[0] eq 'bookmarks' ) {
        my $alias = join '/', $spec->{skill_name}, @route[ 1 .. $#route ];
        return 1 if eval { $self->_load_skill_named_page($alias) };
    }
    return 0;
}

# _load_editable_named_page($id)
# Resolves one named editor/source route through saved bookmarks first, then smart-routed skill pages.
# Input: page id string without the /app/ prefix.
# Output: page document object or undef when neither a saved page nor a skill route exists.
sub _load_editable_named_page {
    my ( $self, $id ) = @_;
    return if !defined $id || $id eq '';
    return $self->_load_named_page($id) if $self->_saved_page_exists($id);
    return $self->_load_skill_named_page($id);
}

# _load_skill_named_page($id)
# Resolves one /app/<id> alias as a smart-routed skill page, including index aliases such as /app/<skill>.
# Input: page id string without the /app/ prefix.
# Output: decorated skill page document object or undef when the id is not an installed skill route.
sub _load_skill_named_page {
    my ( $self, $id ) = @_;
    return if !defined $id || $id eq '';
    my @segments = grep { $_ ne '' } split m{/+}, $id;
    return if !@segments;

    my $dispatcher = $self->_skill_dispatcher;
    my $spec = $self->_resolve_skill_route_spec(@segments);
    return if !$spec || !@{ $spec->{skill_layers} || [] };

    my @route_segments = @{ $spec->{route_segments} || [] };
    my $route_id = @route_segments ? join( '/', @route_segments ) : 'index';
    my $page = eval {
        $dispatcher->_load_skill_page(
            skill_name => $spec->{skill_name},
            route_id   => $route_id,
        );
    };
    return if !$page;
    return $self->_decorate_skill_page_routes($page);
}

# _decorate_skill_page_routes($page, %args)
# Stamps canonical URLs onto a skill page and preserves its explicit route when the /app alias selects another document.
# Input: skill page document object and optional explicit skill_name, route_path, and custom_route_path strings.
# Output: the same page document object with browser route metadata attached.
sub _decorate_skill_page_routes {
    my ( $self, $page, %args ) = @_;
    return $page if ref($page) ne 'Developer::Dashboard::PageDocument';
    return $page if ( $page->{meta}{source_kind} || '' ) ne 'skill';
    my $page_id = $page->id // '';
    return $page if $page_id eq '';

    my $page_url = $self->_saved_page_href($page_id);
    if ( defined $args{skill_name} && defined $args{route_path} ) {
        my ( $app_alias_unavailable, $saved_entry_blocks_edit ) =
          $self->_saved_page_alias_unavailable($page_id);
        my @page_segments = grep { $_ ne '' } split m{/+}, $page_id;
        my $alias_spec = $self->_resolve_skill_route_spec(@page_segments);
        my $alias_owned_by_other_skill = $alias_spec
          && ( $alias_spec->{skill_name} // '' ) ne $args{skill_name};
        my $alias_selects_another_page = 0;
        if ( $alias_spec && !$alias_owned_by_other_skill ) {
            my @alias_route = @{ $alias_spec->{route_segments} || [] };
            if ( @alias_route && $alias_route[0] eq 'bookmarks' ) {
                shift @alias_route;
                $alias_selects_another_page = 1 if !@alias_route;
            }
            if (@alias_route) {
                my $alias_page_id = join '/', $alias_spec->{skill_name}, @alias_route;
                $alias_selects_another_page = 1 if $alias_page_id ne $page_id;
            }
        }
        if ( $app_alias_unavailable || $alias_owned_by_other_skill || $alias_selects_another_page )
        {
            my $edit_alias_unavailable =
              $saved_entry_blocks_edit || $alias_owned_by_other_skill;
            my $skill_url;
            if ( defined $args{custom_route_path} ) {
                $skill_url = $self->_custom_route_href( $args{custom_route_path} );
            }
            else {
                $skill_url = $self->_skill_route_href( $args{skill_name}, $args{route_path} );
            }
            if ( $skill_url ne '' ) {
                $page->{meta}{render_route} = $skill_url;
                $page->{meta}{edit_route}   = $edit_alias_unavailable ? '' : $page_url . '/edit';
                $page->{meta}{source_route} = $skill_url . '?mode=source';
                $page->{meta}{form_action}  = $edit_alias_unavailable ? '' : $page_url . '/edit';
                return $page;
            }
            if ( defined $args{custom_route_path} ) {
                delete @{$page->{meta}}{qw(render_route edit_route source_route form_action)};
                return $page;
            }
        }
    }
    $page->{meta}{render_route} = $page_url;
    $page->{meta}{edit_route}   = $page_url . '/edit';
    $page->{meta}{source_route} = $page_url . '/source';
    $page->{meta}{form_action}  = $page_url . '/edit';
    return $page;
}

# _custom_route_href($path)
# Encodes one decoded custom route as a local browser path while preserving
# path separators and rejecting unsafe absolute paths.
# Input: decoded absolute custom route path string.
# Output: percent-encoded local path, or an empty string for unsafe input.
sub _custom_route_href {
    my ( $self, $path ) = @_;
    return '' if !defined $path || ref($path) || $path !~ m{\A/(?!/)(.*)\z}s;
    my $tail = $1;
    return '' if $tail eq '' || $tail =~ /[\x00-\x1f\x7f]/;
    my @segments = split m{/}, $tail, -1;
    return '' if grep { $_ eq '.' || $_ eq '..' } @segments;
    return '/' . join '/', map { uri_escape( _utf8_bytes($_) ) } @segments;
}

# _skill_route_href($skill_name, $route_path)
# Builds a browser-facing explicit skill route, including all nested skill-name
# segments, with each segment escaped once.
# Input: skill name string and decoded skill route path string.
# Output: canonical /skill/<name>/<route> href, or an empty string for invalid input.
sub _skill_route_href {
    my ( $self, $skill_name, $route_path ) = @_;
    return '' if !defined $skill_name || $skill_name eq '';
    return '' if !defined $route_path;
    my @skill_segments = grep { $_ ne '' } split m{/+}, $skill_name;
    my @route_segments = grep { $_ ne '' } split m{/+}, $route_path;
    return '' if !@skill_segments;
    return '' if !@route_segments && $skill_name !~ m{/};
    return '' if grep { $_ eq '.' || $_ eq '..' } ( @skill_segments, @route_segments );
    return '/skill/' . join '/', map { uri_escape( _utf8_bytes($_) ) } ( @skill_segments, @route_segments );
}

# _page_route_urls($page)
# Resolves the canonical render, plain-text source, and editor URLs for one page, including smart-routed skill aliases.
# Input: page document object.
# Output: hash reference with page_url, form_action, edit, render, and source URL strings.
sub _page_route_urls {
    my ( $self, $page ) = @_;
    my $meta = $page->{meta} || {};
    if ( $meta->{edit_route} || $meta->{render_route} || $meta->{source_route} || $meta->{form_action} ) {
        return {
            page_url    => $meta->{render_route} || '',
            form_action => $meta->{form_action} || '/',
            edit        => $meta->{edit_route} || '',
            render      => $meta->{render_route} || '',
            source      => $meta->{source_route} || '',
        };
    }

    my $page_id = $page->id // '';
    my $source_kind = $meta->{source_kind} || '';
    my $is_saved = $source_kind eq 'saved' && $page_id ne '';
    my $is_transient = $source_kind eq 'transient';
    if ( $is_transient && $meta->{refused_unsaved} ) {

        # A refused editor with no route id stands at the root:
        # Play posts the body to the bare root, and no edit,
        # source or share URL spells the typed text. Tokens
        # allowed changes nothing - an unsaved refusal was
        # never chosen for sharing.
        return { page_url => '/', form_action => '/', edit => '', render => '/', source => '' };
    }
    my $page_url = $is_saved ? $self->_saved_page_href($page_id) : '';
    return {
        page_url    => $is_transient ? $self->{pages}->editable_url($page) : $page_url,
        form_action => $is_saved ? $page_url . '/edit' : '/',
        edit        => $is_saved ? $page_url . '/edit' : ( $is_transient ? $self->{pages}->editable_url($page) : '' ),
        render      => $is_saved ? $page_url : ( $is_transient ? $self->{pages}->render_url($page) : '' ),
        source      => $is_saved ? $page_url . '/source' : ( $is_transient ? $self->{pages}->editable_url($page) : '' ),
    };
}

# _page_response($page, $mode)
# Builds a page response for edit, render, or source mode.
# Issue 658: callers judge the mode through page_request_mode
# and prepare the page only for render, so the edit and source
# shapes here are built from the raw instruction alone.
# Input: page document object and mode string.
# Output: response array reference.
sub _page_response {
    my ( $self, $page, $mode ) = @_;
    my $source = _page_raw_instruction($page);

    if ( $mode eq 'source' ) {
        return $self->_no_editor_shell_or_standing if $self->_editor_disabled;
        return [ 200, 'text/plain; charset=utf-8', $source ];
    }
    if ( $mode eq 'render' ) {
        return [ 200, 'text/html; charset=utf-8', $self->_render_page_html( $page, 'render' ) ];
    }

    return $self->_no_editor_shell_or_standing if $self->_editor_disabled;
    return [ 200, 'text/html; charset=utf-8', $self->_edit_html($page) ];
}

# _edit_html($page)
# Renders the browser edit/source view for a page.
# Input: page document object.
# Output: HTML string.
sub _edit_html {
    my ( $self, $page ) = @_;
    my $raw_source = _page_raw_instruction($page);
    my $source = $raw_source;
    $source =~ s/&/&amp;/g;
    $source =~ s/</&lt;/g;
    $source =~ s/>/&gt;/g;

    my $urls = $self->_page_route_urls($page);
    my $form_action = $urls->{form_action};
    # Issue 625: the client may open a clean saved page with a
    # bare GET only when a disk page truly stands behind the
    # source served. Saved kind alone is not enough: the blank
    # scaffold carries it too, and a just-posted editor can
    # differ from the canonical disk. Exact disk equality is
    # the signal; everything else keeps today's submit.
    my $page_id = $page->id // '';
    my $disk_source = ( $page->{meta}{source_kind} || '' ) eq 'saved' && $page_id ne ''
      ? eval { $self->{pages}->read_saved_entry($page_id) } : undef;
    my $saved_page_attr = defined $disk_source && $disk_source eq $raw_source
      ? ' data-dd-saved-page="1"' : '';

    my $title = $page->as_hash->{title};
    $title =~ s/&/&amp;/g;
    $title =~ s/</&lt;/g;
    $title =~ s/>/&gt;/g;

    my $html = <<'HTML';
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>__TITLE__</title>
  <style>
    :root { --editor-topbar-height: 59px; }
    body { margin: 0; font-family: Arial, Helvetica, sans-serif; background: #eef1f4; color: #1c2733; }
    main { max-width: 1440px; margin: 0 auto; background: transparent; border: 0; padding: 0; }
    .editor-stack {
      position: relative;
      border: 1px solid #2a2f36;
      background: #1f2328;
      overflow: hidden;
    }
    .editor-overlay,
    .instruction-block-editor {
      display: block;
      width: 100%;
      min-height: 48px;
      box-sizing: border-box;
      margin: 0;
      padding: 12px 14px;
      font-family: Menlo, Consolas, "Courier New", monospace;
      font-size: 13px;
      line-height: 21px;
      white-space: pre;
      word-break: normal;
      overflow-wrap: normal;
      overflow: auto;
      tab-size: 4;
      letter-spacing: 0;
    }
    .editor-overlay-viewport {
      position: absolute;
      inset: 0;
      overflow: hidden;
      pointer-events: none;
      background: transparent;
    }
    .editor-overlay {
      position: absolute;
      top: 0;
      left: 0;
      min-width: 100%;
      color: #e6edf3;
      background: transparent;
      unicode-bidi: plaintext;
      direction: ltr;
      will-change: transform;
    }
    .instruction-block-editor {
      position: relative;
      z-index: 1;
      scroll-margin-top: calc(var(--editor-topbar-height) + 8px);
      min-height: 48px;
      color: transparent;
      border: 0;
      resize: vertical;
      background: transparent;
      caret-color: #f8f8f2;
      outline: none;
      -webkit-text-fill-color: transparent;
      unicode-bidi: plaintext;
      direction: ltr;
      overflow: auto;
      scrollbar-gutter: stable both-edges;
    }
    .instruction-block-editor::selection {
      background: rgba(121, 192, 255, 0.35);
      -webkit-text-fill-color: transparent;
    }
    .editor-overlay-placeholder {
      display: block;
      white-space: pre-wrap;
      opacity: 0.7;
    }
    .instruction-source {
      display: none;
    }
    .editor-blocks {
      display: grid;
      gap: 16px;
    }
    .editor-block {
      display: grid;
      gap: 0;
      background: #fff;
      border: 1px solid #d5dde5;
    }
    .editor-block:focus-within {
      box-shadow: 0 0 0 2px #2273c2;
      outline: none;
    }
    .editor-block .editor-stack {
      margin: 12px;
    }
    .editor-block-label {
      display: flex;
      gap: 12px;
      justify-content: space-between;
      align-items: baseline;
      color: #1c2733;
      background: #edf2f7;
      border-bottom: 1px solid #d5dde5;
      padding: 10px 14px;
      font-size: 13px;
    }
    .editor-block-name {
      font: 600 12px/1.4 Menlo, Consolas, "Courier New", monospace;
      letter-spacing: 0.04em;
      text-transform: uppercase;
    }
    .editor-block-state {
      color: #5a6d82;
      font-size: 13px;
      text-align: right;
    }
    .editor-block-missing {
      border: 1px dashed #2273c2;
      background: #f4f9ff;
    }
    .editor-block-missing .editor-block-label {
      background: #e3eefb;
    }
    .editor-block-placeholder {
      margin: 0;
      padding: 12px 14px;
      font: 13px/1.55 Menlo, Consolas, "Courier New", monospace;
      color: #66788d;
    }
    .editor-topbar-logout {
      color: #b9c7d6;
      font-size: 13px;
      margin-left: 14px;
      text-decoration: none;
    }
    .editor-title-input {
      width: 100%;
      scroll-margin-top: calc(var(--editor-topbar-height) + 8px);
      border: 0;
      padding: 12px 14px;
      font-family: Arial, Helvetica, sans-serif;
      font-size: 15px;
      color: #1c2733;
      background: transparent;
      box-sizing: border-box;
      display: block;
      outline: none;
    }
    @media (forced-colors: active) {
      .editor-block:focus-within {
        outline: 2px solid CanvasText;
        outline-offset: 2px;
      }
    }
    .editor-title-area {
      display: block;
      width: 100%;
      scroll-margin-top: calc(var(--editor-topbar-height) + 8px);
      box-sizing: border-box;
      margin: 0;
      padding: 12px;
      border: 0;
      background: transparent;
      color: #e6edf3;
      font-family: Menlo, Consolas, "Courier New", monospace;
      font-size: 14px;
      line-height: 21px;
      white-space: pre;
      resize: vertical;
      outline: none;
    }
    .tok-directive { color: #ffd866; font-weight: normal; text-decoration: underline; text-decoration-thickness: 1px; text-underline-offset: 2px; }
    .tok-separator { color: #5c6370; }
    .tok-html { color: #78dce8; }
    .tok-tag { color: #ff7ab2; }
    .tok-attr { color: #ffcf6a; }
    .tok-value { color: #a9dc76; }
    .tok-css { color: #78dce8; }
    .tok-js { color: #ab9df2; }
    .tok-code { color: #a9dc76; }
    .tok-perl-keyword { color: #ff7ab2; }
    .tok-perl-var { color: #78dce8; }
    .tok-string { color: #ffd866; }
    .tok-comment { color: #727b84; }
    .tok-note { color: #ff6188; }
    a, .chrome-button {
      color: #0b7a75;
      margin-right: 18px;
      text-decoration: none;
    }
    .chrome-button {
      border: 0;
      background: none;
      padding: 0;
      font: inherit;
      cursor: pointer;
    }
    main { display: flex; flex-direction: column; }
    .editor-topbar {
      position: sticky;
      top: 0;
      z-index: 20;
      background: #16212e;
      color: #fff;
      padding: 14px 20px;
      display: flex;
      justify-content: space-between;
      align-items: center;
    }
    .editor-topbar strong { font-size: 17px; }
    .editor-topbar span { font-size: 13px; color: #b9c7d6; margin-left: 8px; }
    .editor-topbar-actions button {
      background: #2273c2;
      color: #fff;
      border: 0;
      padding: 8px 14px;
      margin-left: 8px;
      border-radius: 4px;
      font-size: 13px;
      cursor: pointer;
    }
    .editor-topbar-actions .editor-topbar-preview { background: #31465c; }
    .editor-workspace {
      display: grid;
      grid-template-columns: 240px minmax(0, 1fr) 270px;
      align-items: start;
      min-height: 640px;
    }
    .editor-workspace form {
      background: #f7f9fb;
      padding: 20px;
      min-width: 0;
    }
    .editor-rail {
      background: #1f2f42;
      color: #d7e1ec;
      padding: 16px 12px;
      box-sizing: border-box;
    }
    .editor-rail h2 {
      font-size: 12px;
      margin: 4px 8px 10px;
      text-transform: uppercase;
      letter-spacing: 1px;
      color: #8fa6bd;
    }
    .editor-rail-entry {
      display: block;
      margin-bottom: 3px;
      padding: 8px 10px;
      border-radius: 4px;
      color: #d7e1ec;
      text-decoration: none;
    }
    .editor-rail-entry.active {
      background: #2273c2;
      color: #fff;
    }
    .editor-rail-add {
      cursor: pointer;
    }
    .editor-rail-add .editor-rail-name {
      text-decoration: underline;
    }
    .editor-rail-name {
      font-size: 14px;
      font-family: Consolas, monospace;
    }
    .editor-rail-state {
      float: right;
      font-size: 11px;
      background: #31465c;
      color: #d7e1ec;
      padding: 2px 6px;
      border-radius: 3px;
    }
    .editor-rail-entry.active .editor-rail-state {
      background: #31465c;
      color: #fff;
    }
    .editor-rail-purpose {
      display: block;
      font-size: 12px;
      line-height: 1.5;
      color: #a9bccd;
      margin-top: 2px;
    }
    .editor-rail-entry.active .editor-rail-purpose {
      color: #dbeafe;
    }
    .editor-rail-intro {
      font-size: 12px;
      line-height: 1.5;
      color: #a9bccd;
      margin: 0 8px 12px;
    }
    @media (min-width: 901px) {
      .editor-rail {
        position: sticky;
        top: var(--editor-topbar-height);
        max-height: calc(100vh - var(--editor-topbar-height));
        overflow-y: auto;
      }
    }
    .editor-intro {
      background: #fff;
      border: 1px solid #d5dde5;
      border-left: 4px solid #2273c2;
      padding: 14px 16px;
      margin-bottom: 16px;
    }
    .editor-intro h1 {
      font-size: 19px;
      margin: 0 0 6px;
    }
    .editor-intro p {
      margin: 0;
      font-size: 14px;
      line-height: 1.55;
      color: #435468;
    }
    .editor-guide {
      background: #fff;
      border-left: 1px solid #d5dde5;
      padding: 18px 16px;
      font-size: 13px;
      line-height: 1.55;
      color: #435468;
    }
    .editor-guide h2 {
      font-size: 15px;
      margin: 0 0 10px;
      color: #1c2733;
    }
    .editor-guide h3 {
      font-size: 13px;
      margin: 16px 0 6px;
      color: #1c2733;
    }
    .editor-guide p {
      margin: 0 0 10px;
    }
    .editor-guide p.editor-guide-check {
      background: #eef6ee;
      border: 1px solid #bcd8bc;
      padding: 10px 12px;
      margin-bottom: 12px;
      line-height: 1.5;
    }
    .editor-guide-alert {
      background: #fdf0ef;
      border: 1px solid #e0b4b0;
      padding: 10px 12px;
      margin-bottom: 12px;
      line-height: 1.5;
    }
    .editor-navigation-notice {
      margin: 0 0 12px;
      padding: 10px 12px;
      border: 1px solid currentColor;
      border-radius: 8px;
      line-height: 1.5;
    }
    .editor-navigation-notice:empty {
      display: none;
    }
    .editor-guide ol {
      padding-left: 18px;
      margin: 6px 0;
    }
    .editor-guide li {
      margin: 0;
    }
    @media (max-width: 900px) {
      :root { --editor-topbar-height: 90px; }
      .editor-workspace { grid-template-columns: minmax(0, 1fr); }
      .editor-workspace { display: flex; flex-direction: column; }
      .editor-workspace form { order: -1; }
      .editor-workspace .editor-guide { order: 1; }
    }
    @media print {
      .editor-topbar { position: static; }
      .editor-rail { position: static; max-height: none; overflow: visible; }
    }
  </style>
</head>
<body>
<main>
  __BAR_HTML__
  __CHROME_HTML__
  <div class="editor-workspace">
  __RAIL_HTML__
  <form method="post" action="__FORM_ACTION__" id="instruction-form">
    <input type="hidden" name="mode" id="instruction-mode" value="edit">
    __ORDERING_HTML__
    __NOTICE_HTML__
    __INTRO_HTML__
    <textarea class="instruction-source" id="instruction-source" name="instruction" aria-label="Bookmark source" wrap="off" spellcheck="false" autocapitalize="off" autocomplete="off" autocorrect="off"__SAVED_PAGE_ATTR__>__SOURCE__</textarea>
    <div class="editor-blocks" id="instruction-blocks">__ADDABLES_HTML__</div>
  </form>
  __GUIDE_HTML__
  </div>
</main>
<script>
const ddForm = document.getElementById('instruction-form');
const ddSource = document.getElementById('instruction-source');
const ddMode = document.getElementById('instruction-mode');
const ddBlocks = document.getElementById('instruction-blocks');
const ddPlayButton = document.getElementById('play-button');
const ddLegacySep = ':--------------------------------------------------------------------------------:';
let ddBlockSeq = 0;
function ddEscapeHtml(text) {
  return String(text)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;');
}
function ddStoreToken(tokens, html) {
  tokens.push(html);
  return '\u001eHL' + (tokens.length - 1) + '\u001e';
}
function ddRestoreTokens(text, tokens) {
  if (!Array.isArray(tokens) || !tokens.length) return text;
  return String(text).replace(/\u001eHL(\d+)\u001e/g, function(_, index) {
    return Object.prototype.hasOwnProperty.call(tokens, index) ? tokens[index] : '';
  });
}
function ddHighlightInstruction(text) {
  const state = { section: '', htmlMode: '' };
  return String(text).split('\n').map((line) => ddHighlightLine(line, state)).join('\n');
}
function ddHighlightLine(line, state) {
  if (line === ':--------------------------------------------------------------------------------:') {
    return '<span class="tok-separator">' + ddEscapeHtml(line) + '</span>';
  }
  const match = line.match(/^([A-Za-z][A-Za-z0-9.]*:)(\s*)(.*)$/);
  if (match) {
    state.section = match[1].slice(0, -1).toUpperCase();
    state.htmlMode = '';
    return '<span class="tok-directive">' + ddEscapeHtml(match[1]) + '</span>' +
      ddEscapeHtml(match[2]) +
      ddHighlightSectionText(match[3], state);
  }
  return ddHighlightSectionText(line, state);
}
function ddHighlightSectionText(text, state) {
  const section = state.section || '';
  if (/^CODE\d+$/.test(section)) return ddHighlightPerlLine(text);
  if (section === 'HEAD' || section === 'HTML') return ddHighlightHtmlLine(text, state);
  if (section === 'STASH' || section === 'NOTE') return ddHighlightNoteLine(text);
  return ddEscapeHtml(text);
}
function ddHighlightNoteLine(text) {
  return ddEscapeHtml(text).replace(/(\[%[\s\S]*?%\])/g, '<span class="tok-note">$1</span>');
}
function ddHighlightHtmlLine(text, state) {
  let line = text;
  let output = '';
  while (line.length) {
    if (state.htmlMode === 'script') {
      const closeAt = line.search(/<\/script\s*>/i);
      if (closeAt >= 0) {
        output += ddHighlightJsText(line.slice(0, closeAt));
        const closeText = line.slice(closeAt).match(/^<\/script\s*>/i)[0];
        output += ddHighlightMarkupText(closeText);
        line = line.slice(closeAt + closeText.length);
        state.htmlMode = '';
        continue;
      }
      output += ddHighlightJsText(line);
      line = '';
      continue;
    }
    if (state.htmlMode === 'style') {
      const closeAt = line.search(/<\/style\s*>/i);
      if (closeAt >= 0) {
        output += ddHighlightCssText(line.slice(0, closeAt));
        const closeText = line.slice(closeAt).match(/^<\/style\s*>/i)[0];
        output += ddHighlightMarkupText(closeText);
        line = line.slice(closeAt + closeText.length);
        state.htmlMode = '';
        continue;
      }
      output += ddHighlightCssText(line);
      line = '';
      continue;
    }
    const openAt = line.search(/<(script|style)\b/i);
    if (openAt >= 0) {
      output += ddHighlightMarkupText(line.slice(0, openAt));
      const rest = line.slice(openAt);
      const tagMatch = rest.match(/^<(script|style)\b[\s\S]*?>/i);
      if (!tagMatch) {
        output += ddHighlightMarkupText(rest);
        line = '';
        continue;
      }
      const tagText = tagMatch[0];
      output += ddHighlightMarkupText(tagText);
      line = rest.slice(tagText.length);
      state.htmlMode = tagMatch[1].toLowerCase() === 'script' ? 'script' : 'style';
      continue;
    }
    output += ddHighlightMarkupText(line);
    line = '';
  }
  return output;
}
function ddHighlightMarkupText(text) {
  let html = ddEscapeHtml(text);
  html = html.replace(/(&lt;!--[\s\S]*?--&gt;)/g, '<span class="tok-comment">$1</span>');
  html = html.replace(/(\[%[\s\S]*?%\])/g, '<span class="tok-note">$1</span>');
  html = html.replace(/(&lt;\/?)([A-Za-z0-9:-]+)([^&]*?)(\/?&gt;)/g, function(_, open, tag, attrs, close) {
    let rendered = '<span class="tok-tag">' + open + tag + '</span>';
    rendered += attrs.replace(/([A-Za-z_:][-A-Za-z0-9_:.]*)(\s*=\s*)(&quot;.*?&quot;|'.*?'|[^\s>]+)/g, function(__, name, eq, value) {
      let valueClass = 'tok-value';
      if (name === 'style') valueClass += ' tok-css';
      if (name.startsWith('on')) valueClass += ' tok-js';
      return '<span class="tok-attr">' + name + '</span>' + eq + '<span class="' + valueClass + '">' + value + '</span>';
    });
    rendered += '<span class="tok-tag">' + close + '</span>';
    return rendered;
  });
  return html;
}
function ddHighlightCssText(text) {
  let css = ddEscapeHtml(text);
  const tokens = [];
  css = css.replace(/\/\*[\s\S]*?\*\//g, function(match) {
    return ddStoreToken(tokens, '<span class="tok-comment">' + match + '</span>');
  });
  css = css.replace(/([.#]?[A-Za-z_-][A-Za-z0-9_-]*)(\s*\{)/g, function(_, name, suffix) {
    return ddStoreToken(tokens, '<span class="tok-css">' + name + '</span>') + suffix;
  });
  css = css.replace(/([A-Za-z-]+)(\s*:)/g, function(_, name, suffix) {
    return ddStoreToken(tokens, '<span class="tok-attr">' + name + '</span>') + suffix;
  });
  css = css.replace(/(:\s*)([^;}{]+)/g, function(_, prefix, value) {
    return prefix + ddStoreToken(tokens, '<span class="tok-value tok-css">' + value + '</span>');
  });
  return ddRestoreTokens(css, tokens);
}
function ddHighlightJsText(text) {
  let js = ddEscapeHtml(text);
  const tokens = [];
  js = js.replace(/\/\/[^\n]*/g, function(match) {
    return ddStoreToken(tokens, '<span class="tok-comment">' + match + '</span>');
  });
  js = js.replace(/('(?:\\.|[^'])*'|&quot;(?:\\.|[^&])*?&quot;)/g, function(match) {
    return ddStoreToken(tokens, '<span class="tok-string">' + match + '</span>');
  });
  js = js.replace(/\b(const|let|var|function|return|if|else|for|while|class|new|await|async|try|catch|throw)\b/g, function(match) {
    return ddStoreToken(tokens, '<span class="tok-js">' + match + '</span>');
  });
  return ddRestoreTokens(js, tokens);
}
function ddHighlightPerlLine(text) {
  let perl = ddEscapeHtml(text);
  const tokens = [];
  perl = perl.replace(/(\[%[\s\S]*?%\])/g, function(match) {
    return ddStoreToken(tokens, '<span class="tok-note">' + match + '</span>');
  });
  perl = perl.replace(/(^|\s)(#.*)$/g, function(_, prefix, comment) {
    return prefix + ddStoreToken(tokens, '<span class="tok-comment">' + comment + '</span>');
  });
  perl = perl.replace(/('(?:\\.|[^'])*'|&quot;(?:\\.|[^&])*?&quot;)/g, function(match) {
    return ddStoreToken(tokens, '<span class="tok-string">' + match + '</span>');
  });
  perl = perl.replace(/\b(my|sub|return|if|elsif|else|for|foreach|while|last|next|die|print|use|local|our|state|undef)\b/g, function(match) {
    return ddStoreToken(tokens, '<span class="tok-perl-keyword">' + match + '</span>');
  });
  perl = perl.replace(/([$@%][A-Za-z_][A-Za-z0-9_]*)/g, function(match) {
    return ddStoreToken(tokens, '<span class="tok-perl-var">' + match + '</span>');
  });
  return ddRestoreTokens(perl, tokens);
}
function ddOverlayHtml(text) {
  const source = String(text);
  let html = ddHighlightInstruction(source);
  if (source.endsWith('\n')) html += ' ';
  if (ddBlockBody(source) === ''
    && ddDirectiveName(source.split('\n')[0] || '') === 'STASH') {
    html += '<span class="editor-overlay-placeholder"> This block is already here and empty.</span>';
  }
  return html;
}
function ddTrimSectionText(text) {
  // The server's whitespace, never JavaScript's: JS \s eats a
  // FEFF edge Perl keeps whole, so a FEFF-edged id stored and
  // acked correct was rejected here and alerted on every blur,
  // and a NEL edge Perl trims would stand the other way. One
  // trim shape both sides: Perl's White_Space, FEFF no part.
  // One pass from each end, never an end-anchored regex: that
  // shape is retried at every position of a long interior run
  // that cannot match, so the cost squares with the run the
  // user typed, and direct Play composes often enough to feel
  // it. The set is the standing one whole, FEFF no part.
  const value = String(text);
  let start = 0;
  let end = value.length;
  while (start < end && ' \t\r\n'.indexOf(value[start]) >= 0) start++;
  while (end > start && ' \t\r\n'.indexOf(value[end - 1]) >= 0) end--;
  return value.slice(start, end);
}
function ddSplitInstruction(text) {
  const source = String(text || '').replace(/\r\n/g, '\n');
  const lines = source.split('\n');
  const sections = [];
  let current = [];
  lines.forEach(function(line) {
    if (line === ddLegacySep || /^\s*---\s*$/.test(line)) {
      const chunk = ddTrimSectionText(current.join('\n'));
      if (chunk) sections.push(chunk);
      current = [];
      return;
    }
    current.push(line);
  });
  const tail = ddTrimSectionText(current.join('\n'));
  if (tail) sections.push(tail);
  if (!sections.length) {
    const fallback = ddTrimSectionText(source);
    if (fallback) sections.push(fallback);
  }
  return sections;
}
function ddBlockBody(text) {
  const lines = String(text || '').split('\n');
  const first = (lines[0] || '').replace(/^([A-Za-z][A-Za-z0-9.]*)[\t\n\v\f\r \u0085\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]*:[\t\n\v\f\r \u0085\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]*/, '');
  return ddTrimSectionText([first].concat(lines.slice(1)).join('\n'));
}
function ddBlockStateText(text) {
  // A single-line TITLE renders as an input with its directive
  // prefix stripped, so no label line stands to point at. The
  // test is the widget choice's own: TITLE on the first line,
  // and the trimmed body carrying no newline. A multi-line
  // TITLE keeps its textarea and its visible first line, and
  // every other block stands as before.
  const body = ddBlockBody(text);
  if (ddDirectiveName(String(text || '').split('\n')[0] || '') === 'TITLE'
    && body.indexOf('\n') === -1) {
    return body === '' ? 'Present - empty, the title of the page' : 'Present - the title of the page';
  }
  return body === '' ? 'Present - empty, first line labels the block' : 'Present - first line labels the block';
}
function ddBlockText(block) {
  const input = block.querySelector('.editor-title-input');
  if (input) return 'TITLE: ' + input.value;
  const area = block.querySelector('.editor-title-area');
  if (area) return area.value;
  const editor = block.querySelector('.instruction-block-editor');
  return editor ? editor.value : '';
}
function ddSetBlockHead(block, text, index) {
  const name = block.querySelector('.editor-block-name');
  const state = block.querySelector('.editor-block-state');
  if (name) name.textContent = ddBlockLabel(text, index);
  if (state) state.textContent = ddBlockStateText(text);
}
function ddRemovePlaceholder(name) {
  const holder = ddBlocks.querySelector('.editor-block-missing[data-section="' + name + '"]');
  if (holder) holder.remove();
}
// A block is built and first synced while detached, when
// every height reads zero, so the overlay's growth check
// cannot run there; syncing again once the block stands in
// the page lets the editor grow to its overlay before the
// user sees it.
function ddSyncBlock(block) {
  const editor = block.querySelector('.instruction-block-editor');
  const highlight = block.querySelector('.editor-overlay');
  if (!editor || !highlight) return;
  ddAutoResizeEditor(editor);
  ddSyncEditorOverlay(editor, highlight);
}
function ddInsertBlockInOrder(newBlock, name) {
  const rank = ddSectionRank(name);
  const children = Array.prototype.slice.call(ddBlocks.children);
  for (let i = 0; i < children.length; i += 1) {
    const child = children[i];
    let childName = child.getAttribute('data-section') || '';
    if (!childName) childName = ddBlockLabel(ddBlockText(child), i);
    if (ddSectionRank(childName) > rank) {
      ddBlocks.insertBefore(newBlock, child);
      ddSyncBlock(newBlock);
      return;
    }
  }
  ddBlocks.appendChild(newBlock);
  ddSyncBlock(newBlock);
}
function ddComposeInstruction() {
  const blocks = Array.prototype.slice.call(ddBlocks.querySelectorAll('.editor-block:not(.editor-block-missing)'))
    .map(function(block) { return ddTrimSectionText(ddBlockText(block)); })
    .filter(function(text) { return text !== ''; });
  const source = blocks.length ? blocks.join('\n' + ddLegacySep + '\n') + '\n' : '';
  ddSource.value = source;
  return source;
}
function ddDirectiveName(line) {
  const match = String(line).match(/^([A-Za-z][A-Za-z0-9.]*)\s*:/);
  return match ? match[1].toUpperCase() : '';
}
function ddHighestCodeDirective(text) {
  let highest = 0;
  String(text).split('\n').forEach(function(line) {
    const match = String(line).match(/^(CODE)(\d+)\s*:/i);
    if (!match) return;
    const number = parseInt(match[2], 10);
    if (number > highest) highest = number;
  });
  return highest;
}
function ddNextDirectiveForContext(textBefore, fullText) {
  const directives = {};
  String(fullText).split('\n').forEach(function(line) {
    const name = ddDirectiveName(line);
    if (name) directives[name] = 1;
  });
  const priorLines = String(textBefore).split('\n');
  let priorDirective = '';
  for (let index = priorLines.length - 1; index >= 0; index -= 1) {
    const name = ddDirectiveName(priorLines[index]);
    if (!name) continue;
    priorDirective = name;
    break;
  }
  if (priorDirective === 'TITLE') {
    if (!directives.BOOKMARK) return 'BOOKMARK: ';
    return directives.HTML ? '' : 'HTML: ';
  }
  if (priorDirective === 'BOOKMARK') {
    if (!directives.NOTE) return 'NOTE: ';
    if (!directives.STASH) return 'STASH: ';
    return directives.HTML ? '' : 'HTML: ';
  }
  if (priorDirective === 'NOTE' || priorDirective === 'STASH') {
    return directives.HTML ? '' : 'HTML: ';
  }
  if (priorDirective === 'HTML' || /^CODE\d+$/.test(priorDirective)) {
    return 'CODE' + (ddHighestCodeDirective(fullText) + 1) + ': ';
  }
  return '';
}
function ddApplyDirectiveAssist(editor) {
  if (editor.selectionStart !== editor.selectionEnd) return false;
  const caret = editor.selectionStart;
  const value = editor.value;
  const lineStart = value.lastIndexOf('\n', Math.max(caret - 1, 0) - 1) + 1;
  const lineEndAt = value.indexOf('\n', caret);
  const lineEnd = lineEndAt >= 0 ? lineEndAt : value.length;
  const line = value.slice(lineStart, lineEnd);
  if (line !== ':---' || caret !== lineEnd) return false;

  const textBefore = value.slice(0, lineStart);
  const textAfter = value.slice(lineEnd);
  const nextDirective = ddNextDirectiveForContext(textBefore, value);
  let replacement = ':--------------------------------------------------------------------------------:';
  let nextCaret = lineStart + replacement.length;
  if (nextDirective) {
    replacement += '\n' + nextDirective;
    nextCaret += 1 + nextDirective.length;
  }
  editor.value = textBefore + replacement + textAfter;
  editor.setSelectionRange(nextCaret, nextCaret);
  return true;
}
function ddSyncEditorOverlay(editor, highlight) {
  if (!editor || !highlight) return;
  highlight.style.minWidth = Math.max(editor.scrollWidth, editor.clientWidth) + 'px';
  highlight.style.minHeight = Math.max(editor.scrollHeight, editor.clientHeight) + 'px';
  if (highlight.scrollHeight > editor.offsetHeight) {
    editor.style.height = highlight.scrollHeight + 'px';
    highlight.style.minHeight = editor.style.height;
  }
  highlight.style.transform = 'translate(' + (-editor.scrollLeft) + 'px, ' + (-editor.scrollTop) + 'px)';
}
function ddAutoResizeEditor(editor) {
  if (!editor) return;
  editor.style.height = 'auto';
  editor.style.height = Math.max(editor.scrollHeight, 48) + 'px';
}
function ddRenderEditor(editor, highlight) {
  highlight.innerHTML = ddOverlayHtml(editor.value);
  ddAutoResizeEditor(editor);
  ddSyncEditorOverlay(editor, highlight);
}
function ddBlockLabel(text, index) {
  const firstLine = String(text || '').split('\n')[0] || '';
  const directive = ddDirectiveName(firstLine);
  return directive || ('SECTION ' + (index + 1));
}
function ddFocusBlock(editor) {
  editor.focus();
  const caret = editor.value.length;
  editor.setSelectionRange(caret, caret);
}
function ddCreateEditorBlock(text, index) {
  const wrapper = document.createElement('div');
  wrapper.className = 'editor-block';

  const labelId = 'editor-block-label-' + (++ddBlockSeq);
  const label = document.createElement('div');
  label.className = 'editor-block-label';
  label.id = labelId;
  const nameSpan = document.createElement('span');
  nameSpan.className = 'editor-block-name';
  const stateSpan = document.createElement('span');
  stateSpan.className = 'editor-block-state';
  label.appendChild(nameSpan);
  label.appendChild(stateSpan);
  wrapper.appendChild(label);

  const directive = ddDirectiveName(String(text || '').split('\n')[0] || '');
  if (directive === 'TITLE') {
    const titleBody = ddBlockBody(text);
    if (titleBody.indexOf('\n') === -1) {
      const input = document.createElement('input');
      input.className = 'editor-title-input';
      input.setAttribute('aria-labelledby', labelId);
      input.value = titleBody;
      wrapper.appendChild(input);
      input.addEventListener('input', function() {
        ddSetBlockHead(wrapper, ddBlockText(wrapper), index);
        ddComposeInstruction();
      });
      input.addEventListener('keydown', function(event) {
        if (event.key !== 'Tab' || event.shiftKey || event.ctrlKey || event.altKey || event.metaKey) return;
        // A locked navigation refuses the mint, and the refusal
        // leaves Tab its default: preventDefault taken first
        // trapped focus in the locked field.
        if (ddNavigating) return;
        event.preventDefault();
        ddInsertBlockAfter(wrapper);
      });
    } else {
      const stack = document.createElement('div');
      stack.className = 'editor-stack';
      wrapper.appendChild(stack);
      const area = document.createElement('textarea');
      area.className = 'editor-title-area';
      area.setAttribute('aria-labelledby', labelId);
      area.wrap = 'off';
      area.spellcheck = false;
      area.rows = String(text).split('\n').length;
      area.value = text;
      stack.appendChild(area);
      area.addEventListener('input', function() {
        ddSetBlockHead(wrapper, area.value, index);
        ddComposeInstruction();
      });
      area.addEventListener('keydown', function(event) {
        if (event.key !== 'Tab' || event.shiftKey || event.ctrlKey || event.altKey || event.metaKey) return;
        // A locked navigation refuses the mint, and the refusal
        // leaves Tab its default: preventDefault taken first
        // trapped focus in the locked field.
        if (ddNavigating) return;
        event.preventDefault();
        ddInsertBlockAfter(wrapper);
      });
    }
    ddSetBlockHead(wrapper, text, index);
    return wrapper;
  }

  const stack = document.createElement('div');
  stack.className = 'editor-stack';
  wrapper.appendChild(stack);

  const viewport = document.createElement('div');
  viewport.className = 'editor-overlay-viewport';
  viewport.setAttribute('aria-hidden', 'true');
  stack.appendChild(viewport);

  const highlight = document.createElement('pre');
  highlight.className = 'editor-overlay';
  viewport.appendChild(highlight);

  const editor = document.createElement('textarea');
  editor.className = 'instruction-block-editor';
  editor.setAttribute('aria-labelledby', labelId);
  editor.wrap = 'off';
  editor.spellcheck = false;
  editor.autocapitalize = 'off';
  editor.autocomplete = 'off';
  editor.autocorrect = 'off';
  editor.value = text;
  stack.appendChild(editor);

  function sync() {
    ddSetBlockHead(wrapper, editor.value, index);
    ddComposeInstruction();
    ddRenderEditor(editor, highlight);
  }

  editor.addEventListener('input', function() {
    ddApplyDirectiveAssist(editor);
    sync();
  });
  editor.addEventListener('scroll', function() {
    ddSyncEditorOverlay(editor, highlight);
  });
  editor.addEventListener('keydown', function(event) {
    if (event.key !== 'Tab' || event.shiftKey || event.ctrlKey || event.altKey || event.metaKey) return;
    // A locked navigation refuses the mint, and the refusal
    // leaves Tab its default: preventDefault taken first
    // trapped focus in the locked field.
    if (ddNavigating) return;
    event.preventDefault();
    ddInsertBlockAfter(wrapper);
  });

  sync();
  return wrapper;
}
function ddNextBlockSeed(afterNode) {
  const blocks = Array.prototype.slice.call(ddBlocks.querySelectorAll('.editor-block:not(.editor-block-missing)'));
  const texts = blocks.map(function(block) { return ddBlockText(block).split('\n')[0]; });
  const fullText = texts.join('\n' + ddLegacySep + '\n');
  let textBefore = '';
  if (afterNode) {
    const index = blocks.indexOf(afterNode);
    if (index >= 0) textBefore = texts.slice(0, index + 1).join('\n' + ddLegacySep + '\n');
  }
  return ddNextDirectiveForContext(textBefore, fullText);
}
function ddRefreshBlockLabels() {
  Array.prototype.slice.call(ddBlocks.querySelectorAll('.editor-block:not(.editor-block-missing)')).forEach(function(block, index) {
    ddSetBlockHead(block, ddBlockText(block), index);
  });
}
function ddInsertBlockAfter(currentBlock) {
  // Keydown fires on a read-only field in every browser, so a
  // locked navigation must refuse the mint itself, never leave
  // a fresh unlocked block behind it.
  if (ddNavigating) return;
  const seed = ddNextBlockSeed(currentBlock);
  const newBlock = ddCreateEditorBlock(seed, ddBlocks.querySelectorAll('.editor-block').length);
  const seeded = ddDirectiveName(String(seed || '').split('\n')[0] || '');
  if (seeded) {
    ddInsertBlockInOrder(newBlock, seeded);
    ddRemovePlaceholder(seeded);
  } else if (currentBlock && currentBlock.nextSibling) {
    ddBlocks.insertBefore(newBlock, currentBlock.nextSibling);
  } else {
    ddBlocks.appendChild(newBlock);
  }
  ddSyncBlock(newBlock);
  ddRefreshBlockLabels();
  ddComposeInstruction();
  ddFocusBlock(newBlock.querySelector('.instruction-block-editor'));
}
function ddSectionRank(name) {
  const order = { TITLE: 0, ICON: 1, HEAD: 2, BOOKMARK: 3, NOTE: 4, STASH: 5, HTML: 6 };
  if (Object.prototype.hasOwnProperty.call(order, name)) return order[name];
  const code = String(name).match(/^CODE(\d+)$/);
  if (code) return 6 + parseInt(code[1], 10);
  return 50;
}
function ddAddSection(name) {
  if (ddNavigating) return;
  const blocks = Array.prototype.slice.call(ddBlocks.querySelectorAll('.editor-block:not(.editor-block-missing)'));
  // Issue 687: one exact-name guard. Present blocks carry no
  // data-section (placeholders only), so identity is read from
  // the block text itself. Exact name only: CODE1 never blocks
  // CODE2, and a second ICON or HEAD click adds nothing.
  // Identity is trimmed the way ddComposeInstruction trims: a
  // leading blank line or spaces in front of ICON or HEAD still
  // composes as that section, so the click must add nothing.
  if (blocks.some(function(block) {
    return ddDirectiveName(ddTrimSectionText(ddBlockText(block)).split('\n')[0] || '') === name;
  })) return;
  const newBlock = ddCreateEditorBlock(name + ':', blocks.length);
  ddInsertBlockInOrder(newBlock, name);
  ddRemovePlaceholder(name);
  ddRefreshBlockLabels();
  ddComposeInstruction();
  ddFocusBlock(newBlock.querySelector('.instruction-block-editor'));
}
function ddLoadBlocks(text) {
  Array.prototype.slice.call(ddBlocks.querySelectorAll('.editor-block:not(.editor-block-missing)')).forEach(function(block) { block.remove(); });
  const sections = ddSplitInstruction(text);
  if (!sections.length) sections.push('TITLE: Untitled');
  sections.forEach(function(section, index) {
    ddInsertBlockInOrder(ddCreateEditorBlock(section, index), ddBlockLabel(section, index));
  });
  ddRefreshBlockLabels();
  ddComposeInstruction();
}
// Issue 612: the focusout autosave must never beat an editor
// action. Pointerdown on Play moves focus out of the form before
// the click arrives (and tabbing to Play does the same before
// Enter or Space), so a bare zero-millisecond autosave submitted
// in edit mode first and Play after typing only saved. Focus or
// pointer intent headed for an action button defers the autosave;
// the action's click is then the one submit, in its own mode.
// Leaving an action without activating it, or releasing a pointer
// that never clicked, runs the deferred autosave, so no edit is
// dropped either. One explicit action stands per page, so a
// double Play cannot save twice. A blur autosave itself stands
// deferred briefly, never posted at once: a Play press that
// follows the blur inside that window cancels the pending
// autosave and its click is the one POST of the edit, in render
// mode, so the same edit is never saved twice and the render
// still opens. A page restored from the back-forward cache
// starts again with the guards down, or it could never save.
const ddPreviewButton = document.getElementById('editor-preview-button');
const ddSaveButton = document.getElementById('editor-save-button');
const ddEditorActions = [ddPlayButton, ddPreviewButton, ddSaveButton].filter(function(button) { return button; });
// One save state, never a pile of one-way flags: what the server
// confirmed (ddSavedInstruction), what stands posted and
// unanswered (ddPostedInstruction with its promise), whether an
// autosave was asked for during that flight (ddAutosaveQueued),
// whether an action stands waiting on the answer, and whether
// the page is already leaving by a form submit or a render.
// Every decision reads the current instruction against saved
// and posted, so a no-op Save bricks nothing, a fresh edit is
// always a fresh edit, and closing answers for exactly what is
// neither saved nor posted.
let ddNavigating = false;
let ddActionWaiting = false;
let ddPostedInstruction = null;
let ddAutosaveQueued = false;
let ddActionIntent = false;
let ddAutosaveDeferred = false;
let ddReleaseTimer = null;
let ddAutosaveTimer = null;
let ddAutosavePromise = null;
let ddSavedInstruction = null;
let ddAutosavePlayUrl = null;
let ddGeneration = 0;
let ddWaitingAction = null;
let ddSubmittedInstruction = null;
let ddSubmittedMode = null;
let ddDoubtedInstruction = null;
let ddPostedKeepalive = true;
let ddPostedBytes = 0;
// Issue 631: the ruled bounds, one constant each. A save fetch
// unanswered at thirty seconds is given up, by abort where the
// browser has one and by a race timer where it does not, into
// the same lost-answer path. Keepalive shares are timestamped
// holds, never a bare counter: a flight hold releases on settle
// and never decays, because its bound settles it; a beacon hold
// answers nothing and decays after 120 seconds, and so does a
// closing fetch hold once a cache restore shows it was frozen,
// the one carrier that could otherwise hold its share for the
// page life. Decay is per hold, judged on every read, so two
// holds of different ages beside a live flight count exactly.
const ddAutosaveTimeoutMs = 30000;
const ddKeepaliveDecayMs = 120000;
let ddKeepaliveHolds = [];
let ddClosingSeq = 0;
let ddLoadedInstruction = null;
const ddLoadedSavedPage = !!(ddSource.getAttribute && ddSource.getAttribute('data-dd-saved-page') === '1');
let ddClosingCarrier = false;
let ddClosingInstruction = null;
let ddRenderOwedText = null;
let ddPendingRender = null;
let ddRefusedInstruction = null;
let ddSessionExpired = false;
let ddNavigationTimer = null;
let ddNavigationNotice = null;
let ddNavigationInstruction = null;
let ddNavigationMode = null;
function ddHoldKeepalive(bytes, kind) {
  if (!bytes) return null;
  const hold = { bytes: bytes, at: Date.now(), kind: kind,
    decays: kind === 'beacon' };
  ddKeepaliveHolds.push(hold);
  return hold;
}
function ddReleaseKeepalive(hold) {
  // Idempotent: a hold already decayed off the list releases
  // nothing twice when its carrier finally settles.
  if (!hold) return;
  const index = ddKeepaliveHolds.indexOf(hold);
  if (index >= 0) ddKeepaliveHolds.splice(index, 1);
}
function ddKeepaliveHeldBytes() {
  const now = Date.now();
  ddKeepaliveHolds = ddKeepaliveHolds.filter(function(hold) {
    return !(hold.decays && now - hold.at >= ddKeepaliveDecayMs);
  });
  return ddKeepaliveHolds.reduce(function(total, hold) {
    return total + hold.bytes;
  }, 0);
}
function ddTellSaveUnknown() {
  // A lost answer in words that claim neither side: never saved,
  // because nothing confirmed it, and never refused, because
  // the server may stand at the posted text whole. No route, id
  // or typed text rides the words.
  window.alert('Save failed: no answer came back, so the save was not confirmed and whether the edit was stored is unknown. The edit is still here - Save or Play to try again.');
}
function ddLockEditor(locked) {
  // A navigation standing is the page leaving: what is typed
  // into it races a carrier nobody can order - the slow submit
  // may land before or after any ack over it, and no client
  // state can tell which, so the same observable close would
  // owe a re-carry in one world and silence in the other. The
  // editor stands read-only from the moment the page navigates
  // until a cache restore revives it; read-only, never disabled,
  // so the form still carries its fields whole.
  ddSource.readOnly = locked;
  // Every editable field the script builds, title included:
  // one class read-only beside a typeable title is no lock at
  // all, and the typing races the carrier exactly as before.
  ['.instruction-block-editor', '.editor-title-input',
   '.editor-title-area'].forEach(function(selector) {
    Array.prototype.slice.call(ddBlocks.querySelectorAll(selector))
      .forEach(function(area) { area.readOnly = locked; });
  });
  Array.prototype.slice.call(
    ddBlocks.querySelectorAll('.editor-block')
  ).forEach(function(block) {
    if (!block.querySelector) return;
    ['.instruction-block-editor', '.editor-title-input',
     '.editor-title-area'].forEach(function(selector) {
      const area = block.querySelector(selector);
      if (area) area.readOnly = locked;
    });
  });
}
function ddExpectedBookmark(instruction) {
  // The page this instruction asks to save, last BOOKMARK
  // winning as the server parses it, or null where it names
  // none and the route id stands.
  let expected = null;
  if (/^===\s*[A-Z][A-Z0-9.]*\s*===/m.test(String(instruction))) {
    // Modern, as the server judges it, and every BOOKMARK
    // header walked: a duplicate's last header is the page
    // stored, so expecting the first alerted over a save that
    // landed whole and left it unsaved for ever.
    const headers = /^===\s*BOOKMARK\s*===\s*$([\s\S]*?)(?=^===\s*[A-Z][A-Z0-9.]*\s*===|$(?![\s\S]))/gm;
    let modern;
    while ((modern = headers.exec(String(instruction))) !== null)
      expected = ddTrimSectionText(modern[1]);
  } else {
    ddSplitInstruction(instruction).forEach(function(section) {
      if (ddDirectiveName(section.split('\n')[0] || '') === 'BOOKMARK')
        expected = ddBlockBody(section);
    });
  }
  return expected === '' ? null : expected;
}
const ddEditorFormAction = ddForm.action;
function ddRouteBookmark() {
  // A bookmarkless instruction saves the page its editor route
  // names, so an expected id always stands: without it a
  // spoofed acknowledgement named its own page, or dot segments
  // a browser normalises to /logout, and was believed whole.
  // The form action is /app/ and the escaped id and /edit, the
  // id greedy so a nested id ending in edit stands whole; the
  // root names no page, and the server acks nothing there
  // without a BOOKMARK.
  const path = String(ddEditorFormAction || '')
    .replace(/^[A-Za-z][A-Za-z0-9+.-]*:\/\/[^/]+/, '');
  const match = path.match(/^\/app\/(.+)\/edit(?:[?#].*)?$/);
  if (!match) return null;
  try {
    return match[1].split('/').map(function(segment) {
      return decodeURIComponent(segment);
    }).join('/');
  } catch (e) { return null; }
}
function ddForgetServerState() {
  // A carrier whose answer was lost, discarded or never owed
  // may have stored its text whole: what loaded or was acked
  // before it is no longer what the disk is known to hold.
  // Nothing known saved is the honest state, so a revert typed
  // back is a real edit again, never Played bare over the text
  // that carrier stored, and never dropped as already saved.
  ddSavedInstruction = null;
  ddLoadedInstruction = null;
  ddAutosavePlayUrl = null;
  // The submitted text goes too: a flight stored whole and
  // answered 500 over a landed submit is a carrier nobody
  // answered, so the submit alone no longer names the disk -
  // standing, it judged a revert to itself unsaved nowhere and
  // the disk stood at the lost text for good.
  if (ddSubmittedInstruction !== null)
    ddDoubtedInstruction = ddSubmittedInstruction;
  ddSubmittedInstruction = null; ddSubmittedMode = null;
}
function ddCancelNavigationTimer() {
  if (ddNavigationTimer !== null) {
    window.clearTimeout(ddNavigationTimer);
    ddNavigationTimer = null;
  }
}
function ddShowNavigationNotice(words) {
  if (!ddNavigationNotice) {
    ddNavigationNotice = document.createElement('p');
    ddNavigationNotice.setAttribute('role', 'status');
    ddNavigationNotice.className = 'editor-navigation-notice';
    ddForm.insertBefore(ddNavigationNotice, ddForm.firstChild || null);
  }
  ddNavigationNotice.textContent = words;
}
function ddBeginNavigation(mode) {
  // The guard holds, never a brick. A navigation locks the
  // editor and posts no duplicate while it stands honestly in
  // flight, but no event a browser guarantees names Esc, Stop or
  // a server that simply hangs: only time passes. Sixty seconds,
  // twice the thirty the fetch abort already treats as
  // unanswered, is the bound. Past it the navigation is judged
  // exactly as a cache restore judges one - a carrier of a
  // different text makes the disk unknown, a bare GET or an
  // untouched page doubts nothing - the editor unlocks, the
  // state is named in words, and nothing is re-submitted unasked:
  // an explicit press retries the text whole, and a close warns
  // or carries it, because unknown is never saved. A slow page
  // that lands after all simply lands; the notice and the unlock
  // cost it nothing.
  ddNavigating = true; ddLockEditor(true);
  // The text this navigation itself carries or just had acked:
  // beforeunload and pagehide fire for the editor's own leaving
  // too, and that text is owed nobody a second copy or a warning.
  ddNavigationInstruction = ddComposeInstruction();
  ddNavigationMode = mode || null;
  if (ddNavigationNotice) ddNavigationNotice.textContent = '';
  ddCancelNavigationTimer();
  const generation = ddGeneration;
  ddNavigationTimer = window.setTimeout(function() {
    ddNavigationTimer = null;
    if (generation !== ddGeneration || !ddNavigating) return;
    const known = ddSavedInstruction !== null
      ? ddSavedInstruction : ddLoadedInstruction;
    const unconfirmed = [];
    if (ddAutosavePromise) unconfirmed.push(ddPostedInstruction);
    if (ddSubmittedInstruction !== null) unconfirmed.push(ddSubmittedInstruction);
    if (ddDoubtedInstruction !== null) unconfirmed.push(ddDoubtedInstruction);
    if (ddClosingCarrier) unconfirmed.push(ddClosingInstruction);
    const doubted = unconfirmed.some(function(text) { return text !== known; });
    if (doubted) ddForgetServerState();
    ddSubmittedInstruction = null; ddSubmittedMode = null;
    // The watchdog gave up on that navigation whole: a render
    // parked behind its flight must never open unasked on a
    // late ack, over text typed since the unlock.
    ddPendingRender = null; ddActionWaiting = false; ddWaitingAction = null;
    ddNavigating = false;
    ddLockEditor(false);
    ddMode.value = 'edit';
    ddForm.action = ddEditorFormAction;
    ddShowNavigationNotice(doubted
      ? 'The last save may not have finished: the server never '
        + 'confirmed it. The editor is unlocked again - Save or '
        + 'Play to retry it.'
      : 'The page did not finish loading, so the editor is '
        + 'unlocked again. Nothing unsaved was lost.');
  }, 60000);
}
function ddCancelAutosaveTimer() {
  if (ddAutosaveTimer !== null) {
    window.clearTimeout(ddAutosaveTimer);
    ddAutosaveTimer = null;
    return true;
  }
  return false;
}
function ddCancelReleaseTimer() {
  if (ddReleaseTimer !== null) {
    window.clearTimeout(ddReleaseTimer);
    ddReleaseTimer = null;
  }
}
// Issue 627: the ordering the server served this editor with,
// in the one hidden field every carrier already carries whole -
// fetch and beacon through ddEncodedForm, a form submit by the
// form itself, script or none. Base is the revision of the page
// bytes this editor was served or last acked; the sequence is
// when this script started, then a counter every carrier made
// here advances, so this editor's carriers order among
// themselves however the network delivers them and an ack lost
// on the wire never makes the next edit a false conflict. A
// size check that encodes the form burns a number and costs
// nothing: the carrier made after it is sequenced after every
// carrier made before it, which is the whole of the contract.
// No field, or a field this script cannot read whole, is the
// standing editor untouched.
const ddOrderingField = document.getElementById('dd-ordering');
let ddOrdering = null;
if (ddOrderingField) {
  const served = String(ddOrderingField.value || '')
    .match(/^v1:(absent|[0-9a-f]{64}):([0-9a-f]{16,64}):([0-9]{1,15}):([0-9]{1,9})$/);
  if (served) ddOrdering = { base: served[1], editor: served[2],
    started: Date.now(), carrier: 0 };
}
function ddWriteOrdering() {
  if (ddOrdering && ddOrderingField)
    ddOrderingField.value = 'v1:' + ddOrdering.base + ':'
      + ddOrdering.editor + ':' + ddOrdering.started + ':'
      + ddOrdering.carrier;
}
function ddNextCarrier() {
  if (!ddOrdering) return;
  ddOrdering.carrier += 1;
  ddWriteOrdering();
}
ddWriteOrdering();
function ddEncodedForm() {
  // Urlencoded, the spelling the server parses: FormData itself
  // leaves a browser as multipart, which nothing here reads, so
  // a beacon or fetch carrying it would lose the edit silently.
  ddNextCarrier();
  const data = new URLSearchParams();
  new FormData(ddForm).forEach(function(value, key) { data.append(key, value); });
  data.append('dd_autosave', '1');
  return data;
}
function ddUnsavedInstruction() {
  const instruction = ddComposeInstruction();
  // A flight in the air is the pending server state: reverting
  // to what loaded or was acked while a different text stands
  // posted is a real newer edit, or the flight would resurrect
  // the reverted text in silence.
  // A form submit navigating slowly is the same pending state:
  // the page still stands and can be typed in, and the submit
  // landing after a close would resurrect a revert judged
  // against what loaded instead of what was submitted.
  const pending = ddPostedInstruction !== null ? ddPostedInstruction
    : (ddNavigating ? ddSubmittedInstruction : null);
  if (pending !== null)
    return instruction === pending ? null : instruction;
  return instruction === ddSavedInstruction
      || (ddSavedInstruction === null && instruction === ddLoadedInstruction)
    ? null : instruction;
}
function ddOwedInstruction() {
  // Unsaved, or acked over a doubted submit of another text with
  // no flight standing: that submit may have landed after the
  // ack, so a close, Enter or an explicit press owes the standing
  // text a carrier. A passive blur and a queued drain judge
  // unsaved alone, or an ack would be re-carried for ever.
  const unsaved = ddUnsavedInstruction();
  if (unsaved !== null) return unsaved;
  if (ddAutosavePromise) return null;
  const instruction = ddComposeInstruction();
  return ddDoubtedInstruction !== null
      && ddDoubtedInstruction !== instruction ? instruction : null;
}
function ddOwnNavigation() {
  // Only where that navigation really answers for the text: a
  // form submit carrying it, or a render over text acked or
  // loaded whole. A hung submit whose re-carry was refused in
  // words answers for nothing, and its close is still owed.
  if (!ddNavigating || ddNavigationInstruction === null) return false;
  const instruction = ddComposeInstruction();
  return instruction === ddNavigationInstruction
    && (ddSubmittedInstruction === instruction
      || ddSavedInstruction === instruction
      || (ddSavedInstruction === null && ddLoadedInstruction === instruction));
}
function ddAckDestinationStands(ack) {
  // Same-origin ack trusted (Ryan, 18 Dec 2026), but never its
  // destination blind: only the shape a navigation may take
  // stands - this origin, under /app/, no query, fragment,
  // backslash or controls - and an id with an empty segment,
  // trailing or doubled, is no ack, never laundered by
  // dropping the empty part. Percent spellings the one parser
  // stores whole still stand.
  // Spelled as a prefix and a forbidden set, never an
  // end-anchored run: the same shape the trim carried, and a
  // long destination is no place to retry it either.
  if (ack.play_url.indexOf('/app/') !== 0 || ack.play_url.length <= 5
    || /[?#\\\u0000-\u0020\u007f]/.test(ack.play_url)) return false;
  // A leading slash is a spelling the parser stores whole
  // (/app/<page>); a trailing or doubled empty segment is not.
  if (ack.id.replace(/^\//, '').split('/').some(function(segment) { return segment === ''; })) return false;
  // A trusted answer is never a trusted destination: dot segments
  // in any decoded spelling are no page, and a browser
  // normalises /app/../logout out of /app/ whole. A percent
  // slash inside a segment stands - only a segment that is a dot
  // segment, plain, encoded or beside an encoded slash, refuses.
  return ack.play_url.slice(5).split('/').every(function(segment) {
    if (segment === '') return false;
    // A destination that cannot be read whole is no destination:
    // a decode that throws (%zz beside dot segments) refuses,
    // never answers true. Judged at exactly the two decodes the
    // road itself makes - the URL decode to the id as stored,
    // then the server's own one unescape of that id, hex pairs
    // only as Perl reads them - so a double-encoded dot spelling
    // the server refuses as an id is refused here, while a
    // percent spelling stored whole, its href escaped again,
    // stands one level clear and is believed.
    let stored;
    try { stored = decodeURIComponent(segment); } catch (e) { return false; }
    const unescaped = stored.replace(/%([0-9A-Fa-f]{2})/g, function(whole, hex) {
      return String.fromCharCode(parseInt(hex, 16));
    });
    return [stored, unescaped].every(function(spelling) {
      return spelling.split(/[\/\\]/).every(function(part) {
        return part !== '' && part !== '.' && part !== '..';
      });
    });
  });
}
function ddAckContentTypeStands(response) {
  // Issue 630: the acknowledgement is believed only under its
  // own name. The media type must be application/json whole,
  // case-insensitive, parameters and whitespace allowed - never
  // a prefix (application/jsonx, application/json-foo), never
  // containment (a comma-joined duplicated header in either
  // order is no single type), and no header at all is no name.
  // Parameters are judged as parameters, token or quoted, so a
  // comma smuggled past the semicolon is refused with the rest.
  // Whitespace is HTTP optional whitespace, space and tab alone,
  // never the JS space class (a no-break space or vertical tab is
  // no whitespace here), and a quoted parameter carries RFC 9110
  // qdtext and quoted-pair alone, so a control or DEL, bare or
  // laundered by a backslash, is refused with the rest.
  let type;
  try {
    type = response.headers && response.headers.get('content-type');
  } catch (e) { return false; }
  if (typeof type !== 'string') return false;
  const token = "[!#$%&'*+\\-.^_`|~0-9A-Za-z]+";
  const ows = '[ \\u0009]*';
  const qdtext = '[\\u0009 \\u0021\\u0023-\\u005b\\u005d-\\u007e\\u0080-\\u00ff]';
  const quotedPair = '\\\\[\\u0009 \\u0021-\\u007e\\u0080-\\u00ff]';
  const parameter = ows + ';' + ows + token + ows + '=' + ows + '(?:' + token
    + '|"(?:' + qdtext + '|' + quotedPair + ')*")';
  return new RegExp('^' + ows + 'application/json(?:' + parameter + ')*' + ows + '$', 'i')
    .test(type);
}
function ddFetchAutosave(force) {
  if (ddAutosavePromise) {
    // Asked for during a flight: remembered, never discarded.
    // When the answer lands the current instruction is judged
    // again, so an edit blurred in that window saves with no
    // further input.
    ddAutosaveQueued = true;
    return ddAutosavePromise;
  }
  ddCancelAutosaveTimer();
  ddMode.value = 'edit';
  // Unsaved is the one judge, navigation included: a submit
  // navigating slowly leaves a live editor, and a newer or
  // reverted edit over it - even one byte for byte what loaded -
  // saves here while the page stands, because no closing carrier
  // can take a large one at all. The submitted text itself is
  // never posted again.
  let instruction = ddUnsavedInstruction();
  if (instruction === null && force) instruction = ddComposeInstruction();
  if (instruction === null) return null;
  ddAutosaveDeferred = false;
  ddPostedInstruction = instruction;
  const body = ddEncodedForm();
  // The server is the one parser: no expected id is computed
  // here at all, and no token rides the request.
  // Fetch, never a form submit: a submit already navigating to
  // the editor cannot be turned into the render when Play lands
  // while the save stands unanswered, and posting Play anyway
  // would save the same edit twice. Keepalive only inside the
  // spec's 64KiB quota: past it the browser refuses the request
  // outright, so a large page saves by an ordinary fetch while
  // the page stands, and closing over a large unsaved edit
  // warns instead of dropping it (beforeunload below).
  const generation = ddGeneration;
  ddPostedBytes = body.toString().length;
  ddPostedKeepalive = ddKeepaliveHeldBytes() + ddPostedBytes <= 65536;
  const hold = ddPostedKeepalive ? ddHoldKeepalive(ddPostedBytes, 'flight') : null;
  const controller = typeof AbortController !== 'undefined' ? new AbortController() : null;
  let timeout = null;
  // The editor route always, never wherever a Play submit left
  // the form pointing, and a fetch that throws where it stands
  // is a lost answer exactly as a rejection is.
  let ddFlight;
  try {
    ddFlight = fetch(ddEditorFormAction, {
      method: 'POST', body: body, keepalive: ddPostedKeepalive,
      signal: controller ? controller.signal : undefined
    });
  } catch (e) { ddFlight = Promise.reject(e); }
  let givenUp = false;
  let bound = null;
  if (controller) {
    timeout = window.setTimeout(function() { controller.abort(); },
      ddAutosaveTimeoutMs);
  } else {
    // No AbortController is no reason for a flight hung for the
    // page life: a race timer gives it up at the same thirty
    // seconds into the same lost-answer path, the answer body
    // hanging included. The request itself cannot be stopped
    // and may still land server-side, so the disk stands
    // unknown, never refused, and a flight given up is believed
    // by nobody when it lands late - it alerts nothing and acks
    // nothing over a newer edit.
    bound = new Promise(function(resolve, reject) {
      timeout = window.setTimeout(function() {
        givenUp = true;
        reject(new Error('autosave timed out'));
      }, ddAutosaveTimeoutMs);
    });
  }
  const judged = ddFlight.then(function(response) {
    return response.text().then(function(text) {
      if (givenUp || generation !== ddGeneration) return false;
      // The structured acknowledgement, required whole, with no
      // HTML fallback: saved exactly the number 1, a string id
      // and a string play_url. A stale editor 200, a 204, a
      // redirected login page, saved as the string "0", a bare
      // flag naming no page, or a numeric destination stored
      // nothing this page may trust, so each is a shown failure
      // and the edit stays unsaved for Play or close to carry.
      let ack = null;
      try { ack = JSON.parse(text); } catch (e) { ack = null; }
      // A 2xx under the wrong name is an invalid acknowledgement,
      // never a 4xx refusal: it may have stored the edit whole,
      // so the failure below is shown, nothing is marked saved,
      // and the same text blurred again asks again.
      if (!response.ok || response.redirected || !ddAckContentTypeStands(response)
          || !ack || ack.saved !== 1
          || typeof ack.id !== 'string' || ack.id === ''
          || typeof ack.play_url !== 'string' || ack.play_url === ''
          || !ddAckDestinationStands(ack)) {
        // Only an explicit 4xx refusal says nothing was stored.
        // A 2xx without the acknowledgement may have stored it,
        // and a 5xx says the answer failed, never that the write
        // did: a server or proxy dying past the rename answers
        // 500 over a disk standing at the posted text whole.
        const failure = new Error('autosave ' + response.status);
        // Only an unredirected 4xx from the url asked: a 404 a
        // 302 led to, over a write stored whole, says nothing
        // about the write at all.
        // A 401 is the session, never the text: nothing was
        // stored, but the same words save whole once the user
        // signs in again, and a form submit over it would only
        // post the edit into the login page. It stands apart
        // from a refusal of this instruction below.
        failure.ddUnauthenticated = !response.redirected
          && (response.status === 401 || response.status === 407);
        failure.ddRefused = !response.redirected && !failure.ddUnauthenticated
          && response.status >= 400 && response.status < 500;
        // A conflict the server named as one, never a bare 409:
        // a skill page read only and a proxy's own 409 keep the
        // standing words whole.
        failure.ddConflict = !response.redirected && response.status === 409
          && !!ack && ack.conflict === 1;
        // Issue 672: the missing BOOKMARK is named only when the
        // server named it - the structured JSON error, exact,
        // under its own content type. Never a status alone (a
        // skill 409 and a conflict 409 ride this path), never
        // client state, never the words as plain text.
        failure.ddNoBookmark = failure.ddRefused
          && ddAckContentTypeStands(response)
          && !!ack && ack.error === 'no BOOKMARK to save';
        throw failure;
      }
      // An ack never answers a doubted submit, however many
      // carriers stand over it: the doubt stands until a restore
      // judges it, and every close or press owes the text again.
      ddRefusedInstruction = null;
      ddSessionExpired = false;
      ddAutosavePlayUrl = ack.play_url;
      ddSavedInstruction = instruction;
      // The ack names the revision it left standing: the next
      // carrier follows that, never the bytes this editor was
      // served, however the server normalised the text.
      if (ddOrdering && typeof ack.revision === 'string'
          && /^[0-9a-f]{64}$/.test(ack.revision)) {
        ddOrdering.base = ack.revision;
        ddWriteOrdering();
      }
      // An ack outranks an unconfirmed submit: the server has
      // just confirmed this text, so the submitted text is no
      // longer the pending state. Standing, it made the acked
      // text unsaved for ever, dropped a revert to the submitted
      // text exact, and warned over a large acked edit. But an
      // ack never confirms that submit: it may still land after
      // this answer and put the disk back, so its text stands
      // doubted until a cache restore judges it - a restored
      // page must never believe the ack answered a carrier
      // nobody answered.
      if (ddSubmittedInstruction !== null)
        ddDoubtedInstruction = ddSubmittedInstruction;
      ddSubmittedInstruction = null; ddSubmittedMode = null;
      ddClosingCarrier = false;
      return true;
    });
  });
  ddAutosavePromise = (bound ? Promise.race([judged, bound]) : judged)
    .catch(function(error) {
    if (generation !== ddGeneration) return false;
    // A lost answer - network, abort, timeout - is not a
    // refusal: the server may stand at the posted text whole.
    if (error && error.ddUnauthenticated) {
      // Known state stands and the text stands owed: no refused
      // text is remembered against a later blur, and every
      // explicit action probes by fetch first until an answer
      // in a session clears this, so nothing is ever submitted
      // whole into a login page.
      ddSessionExpired = true;
      if (ddSubmittedInstruction === instruction) {
        ddDoubtedInstruction = ddSubmittedInstruction;
        ddSubmittedInstruction = null; ddSubmittedMode = null;
      }
      window.alert('Save failed: your session has expired. Sign in again, then Save or Play - the edit is still here.');
      return false;
    }
    if (!error || !error.ddRefused) ddForgetServerState();
    else {
      ddSessionExpired = false;
      // An explicit refusal stored nothing, so the text is still
      // owed whole: a hung submit of it no longer names the
      // pending state (Save again and the close must carry it),
      // and the autosave path stands proven refused for this
      // exact text, so an explicit Play posts the instruction
      // itself instead of meeting the same 409 for ever.
      ddRefusedInstruction = instruction;
      if (ddSubmittedInstruction === instruction) {
        ddDoubtedInstruction = ddSubmittedInstruction;
        ddSubmittedInstruction = null; ddSubmittedMode = null;
      }
    }
    // A conflict the server named is shown in its plain words:
    // the page changed, the edit was not saved, and the way out,
    // and nothing here adopts the newer revision. Only an
    // explicit refusal may say the edit could not be saved; a
    // timeout, abort, network loss, 5xx or a 2xx with no
    // acknowledgement confirmed nothing either way (issue 631).
    // Issue 672's server-named missing BOOKMARK keeps its own
    // teaching words inside the refusal road; the two names
    // come from different structured answers, never one.
    if (error && error.ddConflict)
      window.alert('Save failed: this page has changed since you loaded it, so your edit was not saved. Reload the page to see the newer version - your text is still here.');
    else if (error && error.ddRefused)
      window.alert(error.ddNoBookmark
        ? 'Save failed: this page has no BOOKMARK yet. Add a BOOKMARK first - it names the page and where it is saved - then save again. The edit is still here.'
        : 'Save failed: the edit could not be saved.');
    else ddTellSaveUnknown();
    return false;
  }).then(function(saved) {
    if (timeout !== null) window.clearTimeout(timeout);
    // Released before the generation judge: a flight frozen
    // through a cache restore is no longer this page's answer,
    // but its share is still this page's accounting.
    ddReleaseKeepalive(hold);
    if (generation !== ddGeneration) return false;
    ddAutosavePromise = null;
    ddPostedInstruction = null;
    ddPostedBytes = 0;
    const queued = ddAutosaveQueued;
    ddAutosaveQueued = false;
    // A failure renders nothing and strands no intent, judged
    // before the queued drain: the drain's own ack must never
    // navigate after the alert.
    if (!saved && !(queued && ddComposeInstruction() !== instruction
        && ddRenderOwedText !== null
        && ddRenderOwedText === ddComposeInstruction()))
      ddPendingRender = null;
    ddRenderOwedText = null;
    // A queued edit was never the one that failed: if what
    // stands differs from the flight, it saves now either way.
    if (queued && ddUnsavedInstruction() !== null
        && (saved || ddComposeInstruction() !== instruction)) { ddFetchAutosave(); return saved; }
    if (ddPendingRender !== null) {
      const action = ddPendingRender;
      // Play is a press, not a blur: text acked over a standing
      // navigation opens the render, and a newer edit standing
      // at the ack saves first with the intent kept. A failure
      // renders nothing and strands no intent.
      if (!saved) ddPendingRender = null;
      else if (ddUnsavedInstruction() !== null) ddFetchAutosave();
      else {
        ddPendingRender = null;
        let destination = ddAutosavePlayUrl
          || (action ? action.replace(/([?&])dd_play=1&?/, '$1').replace(/[?&]$/, '') : null)
          || (ddPlayButton && ddPlayButton.getAttribute('data-play-url'))
          || ddEditorFormAction;
        ddBeginNavigation('render');
        window.location.href = destination
          + (destination.indexOf('?') >= 0 ? '&' : '?') + 'dd_render=1';
      }
    }
    return saved;
  });
  return ddAutosavePromise;
}
function ddSubmitEditor(mode, action, explicit) {
  if (explicit) {
    // An activated action consumes its press whole: no release
    // timer stands to autosave behind the click, and no intent
    // stands to swallow a later blur of a newer edit while a
    // slow navigation leaves the page present.
    ddCancelReleaseTimer();
    ddAutosaveDeferred = false;
    ddActionIntent = false;
    if (mode !== 'render') {
      // Save is the latest intent, exactly as Enter is, judged
      // before every no-op: a render parked behind a held probe
      // is superseded even where the posted text is not unsaved
      // and the press itself posts nothing, and a newer edit
      // standing over that flight drains by fetch on its ack,
      // never rendering and never a form navigation for a Save.
      ddPendingRender = null;
      if (ddAutosavePromise && ddUnsavedInstruction() !== null)
        ddAutosaveQueued = true;
    }
  }
  if (explicit && mode === 'render' && ddAutosavePromise
      && ddPendingRender !== null) {
    // One parked render, one navigation - but a newer edit typed
    // over that flight is owed its carrier and that render, never
    // dropped by the early return when the flight fails.
    if (ddUnsavedInstruction() !== null) {
      ddAutosaveQueued = true;
      ddRenderOwedText = ddComposeInstruction();
    }
    return;
  }
  if (ddSessionExpired && !ddAutosavePromise
      && ddUnsavedInstruction() !== null) {
    // The session stood expired at the last answer: an explicit
    // action never form-submits the edit into the login page.
    // It probes by fetch - still expired, the failure is shown
    // and the text stands in the editor; signed in again, the
    // ack saves it and Play renders through the pending path.
    if (mode === 'render') ddPendingRender = action || '';
    else ddPendingRender = null;
    ddFetchAutosave();
    return;
  }
  if (ddNavigating) {
    // No second navigation, ever, but the page still stands:
    // an explicit action over a newer edit saves it by fetch
    // while it can, a large one included, its beforeunload
    // long since fired and no closing carrier able to take it.
    // An unconfirmed form submit standing keeps the render
    // guard whole - Play again posts no second navigation or
    // carrier - but Save over a newer edit is no navigation:
    // it fetches that edit while the page stands, large included,
    // or no closing carrier could ever take it. A bare GET
    // carried nothing, so any action over a newer edit saves it.
    // Play again over a standing submit posts no second carrier
    // at the press - the double-submit guard stands - but the
    // press must not consume the edit for nothing: a newer edit
    // stands deferred, so blurring away from Play itself saves
    // it whole while the page stands, a large one included.
    if (mode !== 'render') ddPendingRender = null;
    if (mode === 'render' && !ddAutosavePromise
        && ddRefusedInstruction !== null
        && ddRefusedInstruction === ddComposeInstruction()) {
      // The autosave was refused in words - a skill page above
      // all, read only and never stored. Play posts the typed
      // instruction itself in render mode, as it does with no
      // navigation standing; the guard holds against carriers
      // nobody answered, never against a proven refusal, or the
      // button would retry that refusal for ever.
      ddSubmittedInstruction = ddRefusedInstruction;
      ddSubmittedMode = 'render';
      ddRefusedInstruction = null;
      if (action) ddForm.action = action;
      ddMode.value = 'render';
      ddComposeInstruction();
      ddBeginNavigation('render');
      ddNextCarrier();
      ddForm.submit();
    } else if (ddSubmittedInstruction !== null && mode === 'render') {
      if (ddUnsavedInstruction() !== null) {
        // A small edit with no flight in front of it still has
        // its closing carrier, so the double-submit guard keeps
        // it deferred. A flight standing is the moment a drain
        // can be owed, small or large: queued behind it, its ack
        // saves the deferred text with no blur and no new input.
        // A large one has no closing carrier and no blur may ever
        // come, so it saves while the page stands either way.
        // The press was Play, so the ack opens the render too.
        ddMode.value = 'edit';
        if (ddAutosavePromise || ddKeepaliveHeldBytes()
            + ddEncodedForm().toString().length > 65536) {
          ddPendingRender = action || '';
          ddFetchAutosave();
        } else { ddAutosaveDeferred = true; ddPendingRender = action || ''; }
      } else if (ddSubmittedMode !== 'render') {
        // The same text, but the standing submit carries an edit,
        // not a render: Save or Enter navigating slowly or hung
        // opened nothing, and Play still asks for the render. The
        // navigation guard and the lock hold whole - no unlock, no
        // second form navigation over a stopped one - the text is
        // re-carried by fetch (the hung submit may never land, so
        // a bare navigation could render the old page) and its ack
        // opens the render. A render submit standing is the
        // control: that render already stands, no duplicate.
        ddPendingRender = action || '';
        ddFetchAutosave(true);
      }
    } else if (ddUnsavedInstruction() !== null) {
      if (mode === 'render') ddPendingRender = action || '';
      ddFetchAutosave();
    } else if (ddDoubtedInstruction !== null
        && ddDoubtedInstruction !== ddComposeInstruction()) {
      // The doubt outside the cache: an ack outranked a submit
      // nobody answered, and that submit may have landed after
      // it with the page still standing. The editor is locked
      // over that navigation, but an explicit Play or Save still
      // asks the page to stand by this text, so it re-carries the
      // text whole, rendering only for Play, never a bare
      // navigation over the late submit or silence under an ack
      // the disk may not honour.
      if (mode === 'render') ddPendingRender = action || '';
      ddFetchAutosave(true);
    } else if (mode === 'render' && ddSubmittedInstruction === null
        && !(ddNavigationMode === 'render'
          && ddComposeInstruction() === ddNavigationInstruction)) {
      // Acked text, no carrier standing and no doubt naming
      // another text: Play opens the render of the text standing
      // now - a newer edit acked over a slow navigation, or an
      // edit navigation that rendered nothing. But a bare GET
      // records no submitted instruction, so the navigation
      // itself must name what it renders: the same snapshot
      // already rendering is the one navigation, never a second
      // GET running the page CODE twice where the first started.
      // The watchdog clears the navigation whole, so a stopped
      // render still retries on a fresh press. A flight standing
      // is unacked text: the render parks behind it and its ack
      // opens it, never a bare GET over the older disk.
      if (ddAutosavePromise) {
        ddPendingRender = action || '';
      } else {
        let destination = ddAutosavePlayUrl
          || (action ? action.replace(/([?&])dd_play=1&?/, '$1').replace(/[?&]$/, '') : null)
          || (ddPlayButton && ddPlayButton.getAttribute('data-play-url'))
          || ddEditorFormAction;
        ddBeginNavigation('render');
        window.location.href = destination
          + (destination.indexOf('?') >= 0 ? '&' : '?') + 'dd_render=1';
      }
    }
    return;
  }
  // Save over a page nobody touched posts nothing: a canonical
  // rewrite for nothing drops sections the parser never knew.
  // Render still opens what stands.
  if (ddActionWaiting) {
    // Latest intent wins, judged first: Play after a waiting
    // Save still renders, and Save after a waiting Play over the
    // same posted text renders nothing - the no-op return below
    // swallowed that Save because the posted text is not unsaved.
    ddWaitingAction = { mode: mode, action: action };
    return;
  }
  if (explicit && !ddAutosavePromise && ddDoubtedInstruction !== null
      && ddDoubtedInstruction !== ddComposeInstruction()
      && ddUnsavedInstruction() === null) {
    // A doubted submit may have landed after the ack over it:
    // an explicit press re-carries the standing text whole,
    // never a bare render of the late submit or silence.
    if (mode === 'render') ddPendingRender = action || '';
    ddFetchAutosave(true);
    return;
  }
  if (explicit && mode !== 'render' && ddUnsavedInstruction() === null) return;
  const instruction = ddComposeInstruction();
  if (explicit && mode === 'render' && action && ddLoadedSavedPage
      && !ddAutosavePromise && ddSavedInstruction === null
      && ddDoubtedInstruction === null && ddRefusedInstruction !== instruction
      && ddLoadedInstruction !== null && instruction === ddLoadedInstruction
      && ddUnsavedInstruction() === null) {
    // Issue 625: Play over a saved page nobody touched posts
    // no carrier at all. The disk already stands exact, so a
    // bare GET renders it; submitting the canonical compose
    // dropped sections the parser never knew.
    ddCancelAutosaveTimer();
    ddCancelReleaseTimer();
    const destination = action.replace(/([?&])dd_play=1&?/, '$1').replace(/[?&]$/, '');
    ddBeginNavigation('render');
    ddSubmittedInstruction = null; ddSubmittedMode = null;
    window.location.href = destination
      + (destination.indexOf('?') >= 0 ? '&' : '?') + 'dd_render=1';
    return;
  }
  if (explicit && (ddAutosavePromise
      || (ddSavedInstruction !== null && instruction === ddSavedInstruction))) {
    // The edit stands posted, or saved, already: this action
    // posts no second save. It waits for the server, then opens
    // the render itself, so Play in the in-flight window is
    // neither duplicated nor dropped. A Save over saved content
    // is a plain no-op that leaves every guard down, and an edit
    // typed since the snapshot is a new edit and goes whole.
    ddActionWaiting = true;
    ddWaitingAction = { mode: mode, action: action };
    const generation = ddGeneration;
    const posted = ddPostedInstruction;
    const finish = function(saved) {
      if (generation !== ddGeneration) return;
      ddActionWaiting = false;
      const latest = ddWaitingAction || { mode: mode, action: action };
      ddWaitingAction = null;
      mode = latest.mode; action = latest.action;
      if (!saved) {
        // The edit that failed is not the edit standing: try the
        // current one whole, exactly once.
        if (ddComposeInstruction() !== posted) ddSubmitEditor(mode, action, true);
        return;
      }
      if (ddComposeInstruction() !== ddSavedInstruction) {
        ddSubmitEditor(mode, action, true);
        return;
      }
      if (mode !== 'render') return;
      let destination = ddAutosavePlayUrl
        || (action ? action.replace(/([?&])dd_play=1&?/, '$1').replace(/[?&]$/, '') : null)
        || (ddPlayButton && ddPlayButton.getAttribute('data-play-url'))
        || ddForm.action;
      ddBeginNavigation('render');
      // A bare GET is no carrier: what it renders stands acked
      // already, and recording the text as submitted made it
      // pending for good - a newer edit acked over the slow
      // navigation changed nothing believed, a revert closed
      // in silence and the acked text posted again and again.
      // Only an unconfirmed form submit is submitted state.
      ddSubmittedInstruction = null; ddSubmittedMode = null;
      window.location.href = destination
        + (destination.indexOf('?') >= 0 ? '&' : '?') + 'dd_render=1';
    };
    if (ddAutosavePromise) { ddAutosavePromise.then(finish); }
    else { finish(true); }
    return;
  }
  ddCancelAutosaveTimer();
  ddCancelReleaseTimer();
  ddBeginNavigation(mode);
  ddSubmittedInstruction = instruction;
  ddSubmittedMode = mode;
  if (action) ddForm.action = action;
  ddMode.value = mode;
  ddComposeInstruction();
  ddNextCarrier();
  ddForm.submit();
}
function ddAutosaveEditor(released) {
  // A navigation, carrier or none, is no reason to drop a
  // blur: unsaved is the one judge. The submitted or acked text
  // itself fetches nothing, so no second carrier stands beside
  // a submit of the same text, and a newer edit over a slow GET
  // or a slow form-submit POST saves while the page stands -
  // a large one has no closing carrier at all.
  if (ddForm.contains(document.activeElement)) return;
  // Focus resting on an action normally means the action may
  // still be activated, so a plain blur leaves it alone. A
  // pointer released without a click has already decided
  // otherwise: that abandoned press saves even with Play
  // focused, or the edit would sit unsaved for good.
  if (!released && ddEditorActions.indexOf(document.activeElement) >= 0) return;
  if (ddRefusedInstruction !== null
      && ddRefusedInstruction === ddComposeInstruction()) return;
  ddFetchAutosave();
}
// No dirty flag anywhere: the standing text against saved,
// posted and loaded is the one truth. A flag an input event sets
// misses every edit the page itself makes - a section added, a
// block inserted by Tab - and those closed in silence.
ddForm.addEventListener('focusout', function(event) {
  if (ddActionIntent || ddEditorActions.indexOf(event.relatedTarget) >= 0) {
    ddAutosaveDeferred = true;
    return;
  }
  // Deferred, never immediate: focus leaving to nowhere may be
  // half of a move to Play, and an autosave posted now would
  // make the Play click a second POST of the same edit. Action
  // intent inside the window cancels this timer and takes the
  // edit over as the deferred autosave its own click, or its
  // abandoned-press timer, answers for.
  ddCancelAutosaveTimer();
  ddAutosaveTimer = window.setTimeout(function() {
    ddAutosaveTimer = null;
    if (ddActionIntent) { ddAutosaveDeferred = true; return; }
    ddAutosaveEditor();
  }, 300);
});
ddForm.addEventListener('focusin', function() {
  ddCancelAutosaveTimer();
});
window.addEventListener('beforeunload', function(event) {
  // A large unsaved edit has no honest closing carrier: beacon
  // and keepalive fetch both stop at the 64KiB quota. It is
  // never dropped silently - the save starts now and the close
  // is warned, so staying lets it land whole.
  if (ddOwnNavigation()) return;
  if (ddAutosavePromise && !ddPostedKeepalive) {
    if (ddUnsavedInstruction() !== null) ddAutosaveQueued = true;
    event.preventDefault();
    event.returnValue = 'A large edit is still saving.';
    return;
  }
  // No submitted-text early return: unsaved judges a held
  // flight beside a revert to the submitted text exact, where
  // the flight may land last and resurrect its text.
  if (ddOwedInstruction() === null) return;
  ddMode.value = 'edit';
  // The quota is cumulative: a keepalive autosave still in
  // flight holds its share, so a newer edit that fits alone
  // may have no closing carrier beside it. Warn, never drop.
  // Held bytes include a flight frozen through a bfcache
  // restore: its carrier still holds the browser quota even
  // though this page's generation no longer owns its answer.
  if (ddKeepaliveHeldBytes()
      + ddEncodedForm().toString().length <= 65536) return;
  // A warned close the user cancels must strand nothing: the
  // newer edit queues behind the flight and leaves when it
  // settles, with no further input.
  if (ddAutosavePromise) ddAutosaveQueued = true;
  else ddFetchAutosave(true);
  event.preventDefault();
  event.returnValue = 'A large unsaved edit is still saving.';
});
function ddClosingAckStands(response, text, instruction) {
  // The saved acknowledgement, required whole exactly as the
  // autosave requires it - its JSON content type included, by
  // the autosave's own judge (issue 630): a genuine ack body
  // under text/html, with no header, or under a prefix name is
  // no save here either - and naming this page where the page
  // names plainly: an ack for another plain page confirms
  // nothing here. An exotic name is the server parser's alone,
  // as issue 612 ruled - a client spelling judge over FEFF,
  // percent or nested names rejected saves the disk stood at
  // whole, so only a plain expected name is compared.
  let ack = null;
  try { ack = JSON.parse(text); } catch (e) { ack = null; }
  if (!response.ok || response.redirected || !ddAckContentTypeStands(response)
      || !ack || ack.saved !== 1
      || typeof ack.id !== 'string' || ack.id === ''
      || typeof ack.play_url !== 'string' || ack.play_url === ''
      || !ddAckDestinationStands(ack)) return false;
  const expected = ddRouteBookmark() || ddExpectedBookmark(instruction);
  const plain = /^[A-Za-z0-9]+(?:[._-][A-Za-z0-9]+)*(?:\/[A-Za-z0-9]+(?:[._-][A-Za-z0-9]+)*)*$/;
  return !(expected && plain.test(expected) && ack.id !== expected);
}
window.addEventListener('pagehide', function() {
  // What is neither saved nor posted is answered for on the way
  // out, whatever timer, press or wait it stood on - inside the
  // blur deferral, over an abandoned press, refocused, or typed
  // while Play waited on a slow fetch. Content already posted
  // gets no second copy, and a page leaving by its own submit
  // sends nothing. The beacon is urlencoded, the one spelling
  // the server parses; the closing carrier stands recorded, so
  // a back-forward restore knows it was never confirmed.
  ddCancelAutosaveTimer();
  ddCancelReleaseTimer();
  ddCancelNavigationTimer();
  ddMode.value = 'edit';
  if (ddOwnNavigation()) return;
  if (ddOwedInstruction() === null) return;
  const body = ddEncodedForm();
  const bytes = body.toString().length;
  const instruction = ddComposeInstruction();
  // Recorded only when handed over, never before a carrier has
  // taken it: a carrier record standing over an edit nobody
  // carried invents a doubt, and the restored page re-carries
  // the loaded text exact for nothing.
  let beaconed = false;
  try {
    beaconed = typeof navigator !== 'undefined' && navigator.sendBeacon
      && navigator.sendBeacon(ddEditorFormAction, body);
  } catch (e) { beaconed = false; }
  // A sendBeacon that throws where it stands - quota, URL or
  // security in some browsers - falls through to the fetch
  // below exactly as a refused one does, never out of pagehide
  // with the closing edit dropped in silence.
  if (beaconed) {
    ddClosingCarrier = true;
    ddClosingInstruction = instruction;
    ddClosingSeq++;
    // A beacon holds its share of the one cumulative quota and
    // answers nothing, so the share stands, timestamped: a
    // restored page closing over a different large edit must
    // see it, or that close goes unwarned with both its carriers
    // refused, and after 120 seconds the carrier is long since
    // landed or died, so the hold decays instead of warning a
    // long-lived page for ever.
    ddHoldKeepalive(bytes, 'beacon');
    return;
  }
  const keepalive = ddKeepaliveHeldBytes() + bytes <= 65536;
  const hold = keepalive ? ddHoldKeepalive(bytes, 'closing') : null;
  let flight;
  try {
    flight = fetch(ddEditorFormAction,
      { method: 'POST', body: body, keepalive: keepalive });
  } catch (e) {
    // Nothing was handed over: no carrier stands recorded and
    // no share stands held for a request that never left.
    ddReleaseKeepalive(hold);
    return;
  }
  ddClosingCarrier = true;
  ddClosingInstruction = instruction;
  const seq = ++ddClosingSeq;
  // Handover is provisional, never saved. This fetch has no
  // timeout, so its answer may land while the page stands or
  // after a cache restore revives it, across any generation:
  // a rejection, or an answer carrying no saved acknowledgement
  // for this page, clears this carrier, leaves the disk unknown
  // and tells the user, and the next autosave or close re-sends
  // the whole edit. The share releases on settle either way. A
  // saved ack releases the share and the carrier record stands,
  // so a restore still doubts the carriers nobody answered
  // beside it: re-carrying an acked text costs one carrier,
  // believing the ack answered them all costs the edit.
  Promise.resolve(flight).then(function(response) {
    return response.text().then(function(text) {
      return ddClosingAckStands(response, text, instruction);
    });
  }).catch(function() { return false; }).then(function(acked) {
    ddReleaseKeepalive(hold);
    if (acked) return;
    if (seq === ddClosingSeq) {
      ddClosingCarrier = false;
      ddClosingInstruction = null;
    }
    ddForgetServerState();
    ddTellSaveUnknown();
  });
});
window.addEventListener('pageshow', function(event) {
  // Only a back-forward cache restore revives a page whose
  // submit-once flags already fired; an ordinary pageshow
  // resets nothing, so the double-submit guard stands.
  if (!event.persisted) return;
  // Guards and flights reset; what is still dirty stands, so an
  // unsaved edit frozen into the cache is still answered for
  // when the restored page closes. A flight, submit or closing
  // carrier standing unconfirmed at the freeze may have stored
  // its text while this page slept, and its answer is discarded
  // below, so the remembered server state goes with it.
  // Only a carrier of a different text makes the disk unknown:
  // an unedited page Played and restored carried what loaded,
  // stored or refused the disk stands there either way, and
  // forgetting it would post a save nobody made and alert over
  // its refusal.
  const known = ddSavedInstruction !== null ? ddSavedInstruction : ddLoadedInstruction;
  const unconfirmed = [];
  if (ddAutosavePromise) unconfirmed.push(ddPostedInstruction);
  // A bare GET is no carrier, restore included: navigating
  // with nothing submitted confirms nothing and doubts nothing,
  // so the ack it stood on survives the freeze.
  if (ddSubmittedInstruction !== null) unconfirmed.push(ddSubmittedInstruction);
  // A submit an ack outranked is still unconfirmed: landing
  // after that ack it put the disk back at its own text while
  // this page believed the acked one. The doubt is consumed
  // here, the navigation it rode being over.
  if (ddDoubtedInstruction !== null) unconfirmed.push(ddDoubtedInstruction);
  ddDoubtedInstruction = null;
  if (ddClosingCarrier) unconfirmed.push(ddClosingInstruction);
  if (unconfirmed.some(function(text) { return text !== known; })) ddForgetServerState();
  // A closing fetch hold this freeze stood over is the frozen
  // closing carrier, the one hold beside a beacon that decays:
  // it has no timeout to settle it, and 120 seconds from the
  // carrier it is long since landed or died. A flight hold
  // never decays here - its thirty second bound settles it
  // across this restore and the settle releases it.
  ddKeepaliveHolds.forEach(function(hold) {
    if (hold.kind === 'closing') hold.decays = true;
  });
  ddClosingCarrier = false;
  ddClosingInstruction = null;
  // The form stands as the editor loaded it, never in the mode
  // or at the destination a pre-freeze Play left standing, or
  // implicit Enter would submit that render again.
  ddMode.value = 'edit';
  ddForm.action = ddEditorFormAction;
  ddDoubtedInstruction = null;
  ddGeneration++;
  ddNavigating = false;
  ddLockEditor(false);
  ddSubmittedInstruction = null; ddSubmittedMode = null;
  ddWaitingAction = null;
  ddActionWaiting = false;
  ddActionIntent = false;
  ddAutosavePromise = null;
  ddPostedInstruction = null;
  ddAutosaveQueued = false;
  ddPendingRender = null;
  ddRefusedInstruction = null;
  ddCancelReleaseTimer();
  ddCancelAutosaveTimer();
  ddCancelNavigationTimer();
  if (ddNavigationNotice) ddNavigationNotice.textContent = '';
});
ddForm.addEventListener('submit', function(event) {
  // Enter goes through the machine: content posted or saved is
  // never submitted again, and a waiting Play keeps the one
  // navigation.
  const instruction = ddComposeInstruction();
  // Enter is the latest edit intent, exactly as Save is: a
  // pending render standing behind a flight is superseded.
  ddPendingRender = null;
  // And a Play standing waiting on the flight, not only a
  // pending render behind one: Enter is the latest intent, so
  // the ack lands and nothing renders.
  if (ddActionWaiting) ddWaitingAction = { mode: 'edit', action: null };
  if (ddNavigating) {
    // Enter is not a second Play: no submit stands beside the
    // navigation in any mode, and a newer edit over it saves by
    // fetch while the page stands.
    event.preventDefault();
    if (ddUnsavedInstruction() !== null) ddFetchAutosave();
    return;
  }
  if (!ddAutosavePromise && !ddActionWaiting
      && ddUnsavedInstruction() === null && ddOwedInstruction() !== null) {
    // Enter over a doubted ack re-carries the standing text,
    // exactly as Save does, never silence because it was acked once.
    event.preventDefault();
    ddFetchAutosave(true);
    return;
  }
  if (ddAutosavePromise || ddActionWaiting || instruction === ddSavedInstruction) {
    event.preventDefault();
    if (ddAutosavePromise && instruction !== ddPostedInstruction) ddAutosaveQueued = true;
    return;
  }
  // Nobody edited, or typing was reverted byte for byte: Enter
  // posts no form at all, exactly as blur and close post nothing.
  if (ddUnsavedInstruction() === null) { event.preventDefault(); return; }
  if (ddSessionExpired) {
    event.preventDefault();
    ddFetchAutosave();
    return;
  }
  ddSubmittedInstruction = instruction;
  ddSubmittedMode = 'edit';
  ddBeginNavigation('edit');
  ddCancelAutosaveTimer();
  ddCancelReleaseTimer();
  ddNextCarrier();
});
ddEditorActions.forEach(function(button) {
  // Intent before focus moves: some browsers never focus a button
  // on click, so relatedTarget alone cannot name where focus went.
  // A fresh press also cancels any release timer a previous press
  // left standing, so that timer can never autosave in the middle
  // of a held press and beat its click.
  function ddNoteActionIntent() {
    ddActionIntent = true;
    ddCancelReleaseTimer();
    if (ddCancelAutosaveTimer()) ddAutosaveDeferred = true;
  }
  button.addEventListener('pointerdown', ddNoteActionIntent);
  button.addEventListener('mousedown', ddNoteActionIntent);
  // Fresh focus on an action decides again: a release timer an
  // abandoned press left standing must not autosave while focus
  // rests here and beat the Enter or Space that follows. Leaving
  // the action unactivated still runs the deferred autosave below.
  button.addEventListener('focus', function() {
    ddCancelReleaseTimer();
    if (ddCancelAutosaveTimer()) ddAutosaveDeferred = true;
  });
  button.addEventListener('focusout', function(event) {
    if (ddForm.contains(event.relatedTarget)) {
      ddActionIntent = false;
      ddAutosaveDeferred = false;
      return;
    }
    if (ddEditorActions.indexOf(event.relatedTarget) >= 0) return;
    ddActionIntent = false;
    if (!ddAutosaveDeferred) return;
    window.setTimeout(function() { ddAutosaveEditor(); }, 0);
  });
});
function ddReleaseActionIntent() {
  if (!ddActionIntent) return;
  // The click that follows a real activation submits at once; a
  // pointer released off the button never clicks, so the deferred
  // autosave stands instead of the edit sitting unsaved. The timer
  // is kept so a fresh press can cancel it before it fires, and a
  // second release cancels the first timer rather than orphaning
  // it to fire under a later held press.
  ddCancelReleaseTimer();
  ddReleaseTimer = window.setTimeout(function() {
    ddReleaseTimer = null;
    ddActionIntent = false;
    if (ddAutosaveDeferred) ddAutosaveEditor(true);
  }, 500);
}
window.addEventListener('pointerup', ddReleaseActionIntent);
// A mouse with no pointer events sets the same intent on
// mousedown, so its mouseup must release it the same way,
// bubbling to the window from wherever it lands, or every later
// blur defers against a press that ended long ago. A real click
// still wins: it cancels the release timer whole, and no
// watchdog stands anywhere, so a press genuinely held never
// autosaves under itself and beats its own click.
window.addEventListener('mouseup', ddReleaseActionIntent);
window.addEventListener('blur', function() {
  // The window losing focus mid-press - Alt-Tab, an OS gesture,
  // a drag out - may deliver no pointerup or pointercancel at
  // all. The press is over either way, so the intent clears and
  // the deferred autosave runs, kept in the release timer as a
  // cancel keeps it, so a fresh press can still take it over.
  if (!ddActionIntent) return;
  ddActionIntent = false;
  ddCancelReleaseTimer();
  if (ddAutosaveDeferred) {
    ddReleaseTimer = window.setTimeout(function() {
      ddReleaseTimer = null;
      ddAutosaveEditor(true);
    }, 0);
  }
});
window.addEventListener('pointercancel', function() {
  ddActionIntent = false;
  ddCancelReleaseTimer();
  // Kept in the release timer, never a bare timeout: a fresh
  // press in the same task cancels it before it can autosave
  // under that press and beat its click.
  if (ddAutosaveDeferred) {
    ddReleaseTimer = window.setTimeout(function() {
      ddReleaseTimer = null;
      ddAutosaveEditor(true);
    }, 0);
  }
});
if (ddPlayButton) {
  ddPlayButton.addEventListener('click', function() {
    // data-play-url is the destination Play uses: the typed
    // instruction is posted there in render mode, so the server
    // saves it and answers the rendered page, never a render of
    // whatever stood saved before the typing. The dd_play marker
    // is what names this as the editor save: an instruction field
    // alone never does, so ordinary posts a bookmark forwards
    // stay on their own path, and a nested id ending in a source
    // or action shape still saves whole.
    const playUrl = (ddPlayButton.dataset && ddPlayButton.dataset.playUrl)
      || ddPlayButton.getAttribute('data-play-url');
    ddSubmitEditor('render', playUrl
      ? playUrl + (playUrl.indexOf('?') >= 0 ? '&' : '?') + 'dd_play=1'
      : playUrl, true);
  });
}
if (ddPreviewButton) {
  ddPreviewButton.addEventListener('click', function() {
    ddSubmitEditor('render', null, true);
  });
}
if (ddSaveButton) {
  ddSaveButton.addEventListener('click', function() {
    ddSubmitEditor('edit', null, true);
  });
}
const ddEditorTopbar = document.querySelector('.editor-topbar');
// Measure the rendered toolbar and publish its height for rail and focus offsets.
// Inputs: none; reads the editor top bar. Output: none; updates the root CSS variable.
function ddUpdateEditorTopbarHeight() {
  if (!ddEditorTopbar) {
    return;
  }
  const height = ddEditorTopbar.getBoundingClientRect().height;
  if (!Number.isFinite(height) || height <= 0) {
    return;
  }
  document.documentElement.style.setProperty('--editor-topbar-height', height + 'px');
}
ddUpdateEditorTopbarHeight();
if (ddEditorTopbar && typeof ResizeObserver === 'function') {
  const ddEditorTopbarResizeObserver = new ResizeObserver(ddUpdateEditorTopbarHeight);
  ddEditorTopbarResizeObserver.observe(ddEditorTopbar);
} else if (ddEditorTopbar) {
  window.addEventListener('resize', ddUpdateEditorTopbarHeight);
}
window.addEventListener('resize', function() {
  Array.prototype.slice.call(ddBlocks.querySelectorAll('.editor-block')).forEach(function(block) {
    const editor = block.querySelector('.instruction-block-editor');
    const highlight = block.querySelector('.editor-overlay');
    ddAutoResizeEditor(editor);
    ddSyncEditorOverlay(editor, highlight);
  });
});
ddSource.value = __SOURCE_JSON__;
ddLoadBlocks(ddSource.value);
// A refused save answered this editor with text nothing stored:
// it stands unsaved, never loaded, or Play would believe it and
// open the old page bare over the refusal.
ddLoadedInstruction = __LOADED_INSTRUCTION__;
</script>
</body>
</html>
HTML

    # One substitution pass over the template alone: replacements
    # are never rescanned, so every literal placeholder word a
    # user typed - form action, source, title, bar, even a word
    # the template no longer carries - stands whole in the text
    # loaded and on disk saved back.
    my ( $section_states, $first_section, $section_bodies ) = _editor_section_states($raw_source);
    my $request_tier = ( $page->{meta}{request_context} || {} )->{tier} || '';
    my %template = (
        TITLE       => $title,
        BAR_HTML    => _editor_topbar_html($title, $urls->{render} || '', $request_tier eq 'helper' ? 1 : 0, _editor_user_html($page)),
        CHROME_HTML => $self->_editor_root_chrome_html($page, $urls),
        RAIL_HTML   => _editor_rail_html($section_states, $first_section, $section_bodies),
        INTRO_HTML  => _editor_intro_html( $section_states, $page->{meta}{missing_address} ),
        GUIDE_HTML  => _editor_guide_html( $section_states, $page->{meta}{source_kind} || '', $page->id // '' ),
        ADDABLES_HTML => _editor_addables_html($section_states),
        NOTICE_HTML => ( $page->{meta}{editor_notice}
            ? '<p class="editor-guide-alert" role="alert">'
              . _escape_html( $page->{meta}{editor_notice} ) . '</p>'
            : '' ),
        LOADED_INSTRUCTION => $page->{meta}{editor_notice} ? 'null' : 'ddComposeInstruction()',
        SOURCE      => $source,
        SOURCE_JSON => _json_for_inline_script($raw_source),
        FORM_ACTION => _escape_html_attr($form_action),
        SAVED_PAGE_ATTR => $saved_page_attr,
        ORDERING_HTML => $self->_ordering_field_html($page),
    );
    $html =~ s/__([A-Z_]+)__/exists $template{$1} ? $template{$1} : "__$1__"/ge;
    return $html;
}

# _editor_root_chrome_html($page, $urls)
# Builds the shared top chrome for an editor page served at
# the root path. The dashboard home page and the root save
# response are dashboard pages, so they carry the shared
# chrome exactly as rendered pages do (issue 401): the
# indicator strip, the WebSocket wiring and the share link.
# The named Editor Workspace route (/app/<id>/edit) is a
# separate workspace surface and keeps its own topbar only.
# Two adjudicated shapes differ from the rendered path
# (CodeRabbit Minors on PR 411): the chrome is built with
# no render URL, so it emits no Play button - the editor
# topbar's Play is the one the editor script wires by id,
# and a second button with that id would never be wired;
# and a transient page's share link is the token URL, so it
# is advertised only when transient token URLs are allowed,
# the same guard the rendered path applies first in
# _render_page_html. Identity gets the same treatment
# (issue 686): the editor topbar already shows the user
# once and, for a helper, Logout with id="logout-url", so
# this caller tells the chrome identity_in_caller and the
# strip carries machine status and the share link only -
# and no strip at all when nothing is left to show.
# Input: page document object and the page route URLs hash
# reference from _page_route_urls.
# Output: chrome HTML string, or an empty string when the
# page is not root-served.
sub _editor_root_chrome_html {
    my ( $self, $page, $urls ) = @_;
    my $ctx = $page->{meta}{request_context} || {};
    return q{} if ( $ctx->{path} || '' ) ne '/';
    my $source_kind = $page->{meta}{source_kind} || '';
    my $share = $urls->{edit} || '';
    $share = q{} if $source_kind eq 'transient' && !_transient_url_tokens_allowed();
    return $self->_top_chrome_html(
        $page,
        {
            edit   => $share,
            render => '',
            source => $urls->{source} || '',
        },
        { identity_in_caller => 1 },
    );
}

# The Editor Workspace section model (issue 303, brought in line
# with the chosen Proposal 1 mock by issue 350): the sections in
# emit order. The rail shows each section with its state word as
# the tag (the 303 ruling, restored on 350 by Ryan's ruling of
# 13 Dec 2026) and a line beneath it: a state line for a section
# on the page, and for a missing section a purpose line that
# teaches what the section is for (issue 370), never a bare
# restatement of its state.
my @EDITOR_SECTION_ORDER = qw(TITLE ICON HEAD BOOKMARK NOTE STASH HTML CODE1);

# The centre placeholder text for a missing addable section, in
# the mock's words (issue 350).
my %EDITOR_ADDABLE_PROSE = (
    HEAD  => 'Add a HEAD block here for meta information and search settings. Most pages can leave it empty.',
    HTML  => 'Add an HTML block here and write what visitors will see. Start with a heading and a short paragraph - this is the main content of the page.',
    CODE1 => 'Add code blocks only if this page needs them. Pressing Tab seeds the next block in sequence, as explained under How Tab works.',
);

# The block-head state span for a missing addable section, in the
# mock's words (issue 350).
my %EDITOR_ADDABLE_STATE = (
    HEAD  => 'Missing - never seeded by Tab, add it from the list',
    HTML  => 'Missing - needed for a first page',
    CODE1 => 'Missing - optional, then CODE2 upward',
);

# _editor_section_states($raw_source)
# Reads a page's true section states from its raw instruction
# source: each section is present, present and empty, or missing.
# Input: raw instruction source string.
# Output: the states hash reference, the first block's name, and
# the bodies hash reference (each present section's body text).
sub _editor_section_states {
    my ($raw_source) = @_;
    my %state;
    my %body;
    my $first;
    my $source = defined $raw_source ? $raw_source : '';
    for my $chunk ( split /^:[-]+:\s*$/m, $source ) {
        $chunk =~ s/\A\s+//;
        $chunk =~ s/\s+\z//;
        next if $chunk eq '';
        my ( $first_line, $rest ) = split /\n/, $chunk, 2;
        my ($name) = $first_line =~ /^([A-Za-z]+\d*)\s*:/;
        next if !defined $name;
        $name = uc $name;
        $first = $name if !defined $first;
        my $body = $first_line;
        $body =~ s/^[A-Za-z]+\d*\s*:\s*//;
        $body = $body . ( defined $rest ? "\n$rest" : '' );
        $body =~ s/\s+\z//;
        $state{$name} = $body eq '' ? 'present and empty' : 'present';
        $body{$name} = $body;
    }
    return ( \%state, $first, \%body );
}

# _editor_rail_tag($name, $state)
# The rail tag for one section: the state word itself, per the
# issue 303 ruling and Ada's corrected specification (present,
# present and empty, missing). Ryan's ruling on issue 350,
# 13 Dec 2026, restored the state words over the mock's tag
# vocabulary.
# Input: section name and its state.
# Output: tag string.
sub _editor_rail_tag {
    my ( $name, $state ) = @_;
    return $state;
}

# _editor_rail_state_line($name, $state, $body)
# The rail description for one section as a state line in the
# mock's words: where the section stands, never what it is for.
# Input: section name, its state, and its body text when present.
# Output: state line string.
sub _editor_rail_state_line {
    my ( $name, $state, $body ) = @_;
    if ( $state eq 'present and empty' ) {
        return 'Already on this page, empty';
    }
    if ( $state eq 'present' ) {
        if ( $name eq 'TITLE' ) {
            my ($first_line) = split /\n/, ( defined $body ? $body : '' );
            return 'Already on this page: ' . _escape_html( defined $first_line ? $first_line : '' );
        }
        return 'Already on this page';
    }
    return 'An icon for the page - click to add it, Tab never creates it'
      if $name eq 'ICON';
    return 'Browser and search settings - click to add it, Tab never creates it'
      if $name eq 'HEAD';
    return 'The name this page is saved under.'
      if $name eq 'BOOKMARK';
    return 'A note kept with the page.'
      if $name eq 'NOTE';
    return 'The visible page content.'
      if $name eq 'HTML';
    return 'First code block, then CODE2, CODE3, CODE4 upward'
      if $name eq 'CODE1';
    return 'The title of the page.'
      if $name eq 'TITLE';
    return 'Data the page keeps for its code to read.'
      if $name eq 'STASH';
    return 'Not on this page yet';
}

# _editor_canonical_states($states)
# One entry per CODE number: CODE03 and CODE3 are the same block,
# the canonical label stands, and a present spelling beats an
# empty or missing one.
# Input: section states hash reference.
# Output: new hash reference.
sub _editor_canonical_states {
    my ($states) = @_;
    my %out;
    my %rank = ( missing => 0, 'present and empty' => 1, present => 2 );
    for my $name ( keys %$states ) {
        my $key = $name;
        if ( $name =~ /\ACODE(\d+)\z/ ) {
            # CODE9999 is the named maximum (Ryan, 18 Dec 2026):
            # zero and anything above it is not listed, however
            # spelled. String work only, so twenty digits can
            # never become scientific notation.
            ( my $digits = $1 ) =~ s/\A0+//;
            next if $digits eq '' || length($digits) > 4;
            $key = "CODE$digits";
        }
        if ( !exists $out{$key}
            || ( $rank{ $states->{$name} } // 0 ) > ( $rank{ $out{$key} } // 0 ) )
        {
            $out{$key} = $states->{$name};
        }
    }
    return \%out;
}

# _editor_code_gaps($states)
# The CODE gaps below the highest present number (issue 598):
# CODE1 excluded, the total missing deciding the bound, never
# one run. Ten or fewer list individually; beyond ten each
# contiguous run collapses to one range, a singleton single.
# Input: section states hash reference.
# Output: highest number, total gaps, and the runs as
# [first, last] pairs.
sub _editor_code_gaps {
    my ($states) = @_;
    # Arithmetic over the present numbers, never a walk of the
    # span: one huge CODE number must not hold the render.
    my @present = sort { $a <=> $b }
      grep { $_ >= 2 }
      map { /\ACODE(\d+)\z/ && ( $states->{$_} || 'missing' ) ne 'missing' ? $1 + 0 : () }
      keys %$states;
    my $highest = @present ? $present[-1] : ( $states->{CODE1} ? 1 : 0 );
    my @runs;
    my $total = 0;
    my $next  = 2;
    for my $n (@present) {
        if ( $n > $next ) {
            push @runs, [ $next, $n - 1 ];
            $total += $n - $next;
        }
        $next = $n + 1;
    }
    return ( $highest, $total, \@runs, \@present );
}

# _editor_gap_label($run)
# One gap run's name: CODE2 single, CODE2-CODE98 a range.
# Input: [first, last] pair.
# Output: label string.
sub _editor_gap_label {
    my ($run) = @_;
    return $run->[0] == $run->[1] ? "CODE$run->[0]" : "CODE$run->[0]-CODE$run->[1]";
}

# _editor_rail_html($states, $first, $bodies)
# Renders the Editor Workspace section rail as the mock stands:
# the heading and intro paragraph, then the sections in emit
# order, each with its tag and its state line, the first block's
# entry highlighted as the current one. A missing HEAD's entry is
# itself the link that adds HEAD; there is no separate button.
# Input: section states hash reference, the first block's name,
# and the bodies hash reference.
# Output: HTML string.
sub _editor_rail_html {
    my ( $states, $first, $bodies ) = @_;
    $states = _editor_canonical_states($states);
    my @names = @EDITOR_SECTION_ORDER;
    my %gap_purpose;
    my ( $highest, $gap_total, $gap_runs, $code_present ) = _editor_code_gaps($states);
    my @code_items = sort { $a->[0] <=> $b->[0] }
      ( ( map { [ $_, 'present' ] } @$code_present ), ( map { [ $_->[0], 'run', $_ ] } @$gap_runs ) );
    for my $item (@code_items) {
        if ( $item->[1] eq 'present' ) { push @names, "CODE$item->[0]"; next; }
        my $run = $item->[2];
        if ( $gap_total <= 10 ) {
            for my $n ( $run->[0] .. $run->[1] ) {
                push @names, "CODE$n";
                $gap_purpose{"CODE$n"} = 'A code block, in number order.';
            }
        }
        else {
            my $label = _editor_gap_label($run);
            push @names, $label;
            my $count = $run->[1] - $run->[0] + 1;
            $gap_purpose{$label} =
              $count == 1 ? 'A code block, in number order.' : "$count code blocks, in number order.";
        }
    }
    my @entries;
    for my $name (@names) {
        my $state = $states->{$name} || 'missing';
        my $entry_class = 'editor-rail-entry';
        $entry_class .= ' active'
          if defined $first && $name eq $first;
        $entry_class .= ' editor-rail-add'
          if ( $name eq 'HEAD' || $name eq 'ICON' ) && $state eq 'missing';
        my $chip_class = 'editor-rail-state';
        my $inner =
            '<span class="editor-rail-name">'
          . $name
          . '</span> <span class="' . $chip_class . '">'
          . _editor_rail_tag( $name, $state )
          . '</span><span class="editor-rail-purpose">'
          . ( $gap_purpose{$name} || _editor_rail_state_line( $name, $state, $bodies->{$name} ) )
          . '</span>';
        my $attrs = '';
        if ( ( $name eq 'HEAD' || $name eq 'ICON' ) && $state eq 'missing' ) {
            $attrs = ' href="#" onclick="ddAddSection(\'' . $name . '\'); return false;"';
        }
        push @entries,
          '<a class="' . $entry_class . '"' . $attrs . '>' . $inner . '</a>';
    }
    return
        '<nav class="editor-rail" aria-label="Page sections"><h2>Page sections - in page order</h2>'
      . '<p class="editor-rail-intro">Sections are emitted in this order: TITLE, ICON, HEAD, BOOKMARK, NOTE, STASH, HTML, then CODE1 upward.</p>'
      . join( '', @entries )
      . '</nav>';
}

# _editor_user_html($page)
# The user name and icon span for the editor topbar, in the same
# shape the top chrome carries: the helper session's username on
# a helper request, otherwise the serving OS user. The username
# is function, not furniture (Ryan's ruling on issue 350,
# 13 Dec 2026, with t/03's pins standing untouched); the address
# and date line that stood beside it in the chrome stays removed.
# Input: page document object.
# Output: HTML string.
sub _editor_user_html {
    my ($page) = @_;
    my $ctx = $page->{meta}{request_context} || {};
    my $user = (
        ( $ctx->{tier} || '' ) eq 'helper' && ( $ctx->{username} || '' ) ne ''
    ) ? $ctx->{username} : ( $ENV{USER} || eval { getpwuid($<) } || 'user' );
    return sprintf q{<span class="user-name-and-icon">&#128129;&#127996; %s</span>},
      _escape_html($user);
}

# _editor_topbar_html($title, $play_url, $show_logout, $user_html)
# Renders the editor page's header bar in the design's dark
# ground, carrying the product name and the page's title, with
# the Play and Save page actions at the right. Play submits the
# form in render mode; Save page submits it in edit mode; the
# page script wires both buttons. (Issue 373 removed the Preview
# button, which duplicated Play's render action; the script's
# lookup of it stands null-guarded and harmless.) The Play control and
# the logout link are function, not furniture (Ryan's ruling on
# issue 350, 13 Dec 2026): Play stands in the bar whenever the
# page has a render URL, in the chrome button's standing shape,
# and the logout link stands when the request tier is helper.
# Input: page title, already escaped for HTML text; the page's
# render URL (may be empty); whether to show the logout link;
# the user name span HTML.
# Output: HTML string.
sub _editor_topbar_html {
    my ( $title, $play_url, $show_logout, $user_html ) = @_;
    my $label = $title eq 'Developer Dashboard' ? 'New page' : $title;
    my $play = '';
    if ( defined $play_url && $play_url ne '' ) {
        $play =
            '<button type="button" class="chrome-button" id="play-button" data-play-url="'
          . _escape_html_attr($play_url) . '" title="Open the rendered page" aria-label="Open the rendered page">Play</button>';
    }
    my $logout = $show_logout ? '<a href="/logout" id="logout-url" class="editor-topbar-logout">Logout</a>' : '';
    return
        '<header class="editor-topbar"><div><strong>Developer Dashboard</strong><span>- '
      . $label
      . '</span></div><div class="editor-topbar-actions">'
      . $play
      . '<button type="button" id="editor-save-button">Save page</button>'
      . ( defined $user_html ? $user_html : '' )
      . $logout
      . '</div></header>';
}

# _editor_intro_html($states, $missing_address)
# Renders the centre's introduction card. On the blank starting
# point it states that starting point; on a page that already
# holds its own blocks it says so in general words. Issue 698:
# a missing named page is neither, and its template blocks must
# never be read as existence, so the missing state travels in
# whole from _missing_named_page_response as the canonical
# address and is stated first, before any block inference.
# Input: section states hash reference, and for a missing named
# page its canonical percent-encoded /app/<id> address, else
# undef.
# Output: HTML string.
sub _editor_intro_html {
    my ( $states, $missing_address ) = @_;
    if ( defined $missing_address && $missing_address ne '' ) {
        return '<section class="editor-intro">'
          . '<h1>This page does not exist yet</h1>'
          . '<p>No page is saved at ' . _escape_html($missing_address)
          . '. This is a blank starting point for that address. '
          . 'Check the address if you expected an existing page; save this page to create it here.</p>'
          . '</section>';
    }
    $states = _editor_canonical_states($states);
    my @others = grep { $_ ne 'TITLE' && $_ ne 'STASH' } @EDITOR_SECTION_ORDER;
    my $blank =
         ( $states->{TITLE} || '' ) eq 'present'
      && ( $states->{STASH} || '' ) eq 'present and empty'
      && !grep { ( $states->{$_} || 'missing' ) ne 'missing' } @others;
    my $text;
    if ($blank) {
        $text =
            '<h1>Start a new page - here is what you actually have</h1>'
          . '<p>This blank editor contains only two blocks: a TITLE block and an empty STASH block. There is no HEAD, HTML or CODE1 block yet. HEAD, HTML and CODE1 are shown below in place, so you can add them in order. ICON, BOOKMARK and NOTE are in the section list.</p>';
    }
    else {
        $text =
            '<h1>Editing this page</h1>'
          . '<p>This page already holds its own blocks. They stand below in the order they are emitted, and the section list carries the state of every section it lists, on the page or not.</p>';
    }
    return '<section class="editor-intro">' . $text . '</section>';
}

# _editor_guide_html($states)
# Renders the Editor Workspace guidance panel as the mock
# stands: the heading and the summary box in the form the page
# takes - the Getting started heading and the starting point box
# on the blank starting point, the This page heading and the
# on-this-page summary on a page that already holds its own
# blocks - then the HEAD alert before How Tab works, and the
# Tab sequence as an ordered list with its closing paragraph.
# The HEAD alert stands only while HEAD is missing.
# Input: section states hash reference, source kind, page id.
# Output: HTML string.
sub _editor_guide_html {
    my ( $states, $source_kind, $page_id ) = @_;
    $source_kind = '' if !defined $source_kind;
    $page_id     = '' if !defined $page_id;
    $states = _editor_canonical_states($states);
    my @listed = @EDITOR_SECTION_ORDER;
    my ( $highest, $gap_total, $gap_runs, $code_present ) = _editor_code_gaps($states);
    push @listed, map { "CODE$_" } @$code_present;
    my @present = grep { ( $states->{$_} || 'missing' ) ne 'missing' } @listed;
    my @missing = grep { ( $states->{$_} || 'missing' ) eq 'missing' } @listed;
    if ( $gap_total && $gap_total <= 10 ) {
        push @missing, map { "CODE$_" } map { $_->[0] .. $_->[1] } @$gap_runs;
    }
    elsif ($gap_total) {
        push @missing,
          "$gap_total code blocks (" . join( ', ', map { _editor_gap_label($_) } @$gap_runs ) . ')';
    }
    my $count   = scalar @present;
    my $list_for = sub {
        my (@items) = @_;
        return '' if !@items;
        return $items[0] if @items == 1;
        return $items[0] . ' and ' . $items[1] if @items == 2;
        return join( ', ', @items[ 0 .. $#items - 1 ] ) . ' and ' . $items[-1];
    };
    # A collapsed gap item stands for many sections; the verb
    # agrees with the sections, never the item count.
    my $missing_sections = @missing + ( $gap_total > 10 ? $gap_total - 1 : 0 );
    my $list = $list_for->(@present);
    my @others = grep { $_ ne 'TITLE' && $_ ne 'STASH' } @EDITOR_SECTION_ORDER;
    my $blank =
         ( $states->{TITLE} || '' ) eq 'present'
      && ( $states->{STASH} || '' ) eq 'present and empty'
      && !grep { ( $states->{$_} || 'missing' ) ne 'missing' } @others;
    my ( $heading, $starting );
    if ($blank) {
        $heading  = 'Getting started';
        $starting =
            '<strong>Your starting point:</strong> '
          . $count
          . ( $count == 1 ? ' block present' : ' blocks present' )
          . ( $count ? " ($list)" : '' )
          . ( @missing
              ? '. ' . $list_for->(@missing) . ( $missing_sections == 1 ? ' is not created yet.' : ' are not created yet.' )
              : ' - every section is on this page.' );
    }
    else {
        $heading  = 'This page';
        $starting =
            '<strong>On this page:</strong> '
          . $count
          . ( $count == 1 ? ' block present' : ' blocks present' )
          . ( $count ? " ($list)" : '' )
          . ( @missing
              ? '. ' . $list_for->(@missing) . ( $missing_sections == 1 ? ' is not created yet.' : ' are not created yet.' )
              : ' - every section is on this page.' );
    }
    my $alert = '';
    if ( ( $states->{HEAD} || 'missing' ) eq 'missing' ) {
        $alert =
            '<p class="editor-guide-alert"><strong>HEAD is easy to miss.</strong> The Tab key never creates a HEAD block. If your page needs meta tags or search settings, add HEAD from the section list.</p>';
    }
    # Issue 672: saving taught the way saving judges it, never by
    # block presence alone. A skill page is read only; a saved or
    # named page saves whatever its BOOKMARK says, because the
    # route fills an empty id; a transient page saves only with an
    # id, and the parser has already trimmed an empty or whitespace
    # BOOKMARK to none. BOOKMARK 0 is an id: judged by length.
    my $saving =
        $source_kind eq 'skill'
      ? 'This is a skill page. Skill pages are read only, so edits here are not saved.'
      : ( $source_kind eq 'saved' || $page_id ne '' )
      ? 'Edits save automatically when you move out of the editor, and Save page saves straight away.'
      : 'This page cannot save yet. Add a BOOKMARK first - it names the page and where it is saved. After that, edits save automatically when you move out of the editor, and Save page saves straight away.';
    return
        '<aside class="editor-guide"><h2>' . $heading . '</h2>'
      . '<p class="editor-guide-check">' . $starting . '</p>'
      . $alert
      . '<h3>How Tab works</h3>'
      . '<p>Tab seeds the next block in this sequence:</p>'
      . '<ol class="editor-guide-tab"><li>TITLE</li><li>BOOKMARK</li><li>NOTE</li><li>STASH</li><li>HTML</li><li>CODE1</li><li>CODE2, then CODE3 upward</li></ol>'
      . '<p>Every section named in the section list that is not on this page yet carries a purpose line there.</p>'
      . '<h3>How saving works</h3>'
      . '<p>' . $saving . '</p>'
      . '</aside>';
}

# _editor_addables_html($states)
# Renders the centre placeholders for the missing addable
# sections (HEAD, HTML, CODE1) in the mock's shape: a block with
# a head carrying the section name and its missing state span,
# and the mock's placeholder text. The page script stands them
# in emit order among the present blocks inside the blocks
# container, and removes one when its section is added.
# Input: section states hash reference.
# Output: HTML string, empty when nothing is addable.
sub _editor_addables_html {
    my ($states) = @_;
    $states = _editor_canonical_states($states);
    my @blocks;
    for my $name (qw(HEAD HTML CODE1)) {
        next if ( $states->{$name} || 'missing' ) ne 'missing';
        push @blocks,
            '<section class="editor-block editor-block-missing" data-section="'
          . $name
          . '"><div class="editor-block-label"><span class="editor-block-name">'
          . $name
          . '</span><span class="editor-block-state">'
          . $EDITOR_ADDABLE_STATE{$name}
          . '</span></div><p class="editor-block-placeholder">'
          . $EDITOR_ADDABLE_PROSE{$name}
          . '</p></section>';
    }
    return join( '', @blocks );
}

# _json_for_inline_script($text)
# Encodes text as JSON for inline script assignment without allowing HTML parser breakouts.
# Input: raw text string.
# Output: JSON string literal safe for inclusion inside a <script> block.
sub _json_for_inline_script {
    my ($text) = @_;
    # An ASCII literal, never UTF-8 bytes: json_encode returns
    # bytes, and bytes spliced into the character HTML upgrade
    # as Latin-1, the ddSource mojibake of issue 625. ascii
    # escapes every non-ASCII codepoint, U+2028 and U+2029
    # included, so the literal is encoding-invariant.
    my $json = json_encode_with_options( _utf8_text( defined $text ? $text : '' ),
        ascii => 1, pretty => 1 );
    $json =~ s/</\\u003c/g;
    $json =~ s/>/\\u003e/g;
    $json =~ s/&/\\u0026/g;
    return $json;
}

# _highlight_instruction_html($source)
# Generates the initial syntax-coloured editor HTML from bookmark source text.
# Input: canonical bookmark instruction text.
# Output: highlighted HTML string for the editable source area.
sub _highlight_instruction_html {
    my ( $self, $source ) = @_;
    my %state = ( section => '', html_mode => '' );
    return join "\n", map { $self->_highlight_editor_line( $_, \%state ) } split /\n/, ( $source // '' ), -1;
}

# _editor_overlay_html($source)
# Generates the browser overlay HTML while preserving the textarea's final blank line geometry.
# Input: canonical bookmark instruction text.
# Output: highlighted HTML string with a trailing sentinel when the source ends in a newline.
sub _editor_overlay_html {
    my ( $self, $source ) = @_;
    my $html = $self->_highlight_instruction_html($source);
    $html .= ' ' if defined $source && $source =~ /\n\z/;
    return $html;
}

# _highlight_editor_line($line, $state)
# Highlights a single bookmark editor line while preserving exact layout.
# Input: raw line text and mutable parser state hash reference.
# Output: highlighted HTML fragment for that line.
sub _highlight_editor_line {
    my ( $self, $line, $state ) = @_;
    if ( $line eq ':--------------------------------------------------------------------------------:' ) {
        return qq{<span class="tok-separator">} . _escape_html($line) . qq{</span>};
    }
    if ( $line =~ /^([A-Za-z][A-Za-z0-9.]*:)(\s*)(.*)\z/ ) {
        my ( $directive, $space, $rest ) = ( $1, $2, $3 );
        $state->{section}   = uc substr( $directive, 0, -1 );
        $state->{html_mode} = '';
        return qq{<span class="tok-directive">} . _escape_html($directive) . qq{</span>}
          . _escape_html($space)
          . $self->_highlight_section_text( $rest, $state );
    }
    return $self->_highlight_section_text( $line, $state );
}

# _highlight_section_text($text, $state)
# Dispatches line highlighting based on the active bookmark section.
# Input: raw line text and mutable parser state hash reference.
# Output: highlighted HTML fragment.
sub _highlight_section_text {
    my ( $self, $text, $state ) = @_;
    my $section = $state->{section} || '';
    return $self->_highlight_perl_text($text) if $section =~ /^CODE\d+$/;
    return $self->_highlight_html_text( $text, $state ) if $section eq 'HEAD' || $section eq 'HTML';
    return $self->_highlight_note_text($text) if $section eq 'STASH' || $section eq 'NOTE';
    return _escape_html($text);
}

# _highlight_note_text($text)
# Highlights TT-style placeholders inside simple text sections.
# Input: raw section line text.
# Output: highlighted HTML fragment.
sub _highlight_note_text {
    my ( $self, $text ) = @_;
    my $html = _escape_html($text);
    $html =~ s{(\[%[\s\S]*?%\])}{<span class="tok-note">$1</span>}g;
    return $html;
}

# _highlight_html_text($text, $state)
# Highlights HTML section text with HTML, CSS, and JavaScript awareness.
# Input: raw section line text and mutable parser state hash reference.
# Output: highlighted HTML fragment.
sub _highlight_html_text {
    my ( $self, $text, $state ) = @_;
    my $line = $text;
    my $out  = '';
    while ( length $line ) {
        if ( ( $state->{html_mode} || '' ) eq 'script' ) {
            if ( $line =~ m{</script\s*>}i ) {
                my ( $before, $close, $after ) = $line =~ m{\A(.*?)(</script\s*>)(.*)\z}is;
                $out .= $self->_highlight_js_text($before);
                $out .= $self->_highlight_markup_text($close);
                $line = $after;
                $state->{html_mode} = '';
                next;
            }
            $out .= $self->_highlight_js_text($line);
            last;
        }
        if ( ( $state->{html_mode} || '' ) eq 'style' ) {
            if ( $line =~ m{</style\s*>}i ) {
                my ( $before, $close, $after ) = $line =~ m{\A(.*?)(</style\s*>)(.*)\z}is;
                $out .= $self->_highlight_css_text($before);
                $out .= $self->_highlight_markup_text($close);
                $line = $after;
                $state->{html_mode} = '';
                next;
            }
            $out .= $self->_highlight_css_text($line);
            last;
        }
        if ( $line =~ m{<(script|style)\b}i ) {
            my ( $before, $tag, $mode_name, $after ) = $line =~ m{\A(.*?)(<(script|style)\b[\s\S]*?>)(.*)\z}is;
            if ( defined $tag ) {
                my $mode = lc($mode_name) eq 'script' ? 'script' : 'style';
                $out .= $self->_highlight_markup_text($before);
                $out .= $self->_highlight_markup_text($tag);
                $line = $after;
                $state->{html_mode} = $mode;
                next;
            }
        }
        $out .= $self->_highlight_markup_text($line);
        last;
    }
    return $out;
}

# _highlight_markup_text($text)
# Highlights markup fragments, tag names, attributes, and inline TT tokens.
# Input: raw HTML-ish text fragment.
# Output: highlighted HTML fragment.
sub _highlight_markup_text {
    my ( $self, $text ) = @_;
    my $html = _escape_html($text);
    $html =~ s{(&lt;!--[\s\S]*?--&gt;)}{<span class="tok-comment">$1</span>}g;
    $html =~ s{(\[%[\s\S]*?%\])}{<span class="tok-note">$1</span>}g;
    $html =~ s{(&lt;/?)([A-Za-z0-9:-]+)([^&]*?)(/?&gt;)}
              {$self->_highlight_tag_markup( $1, $2, $3, $4 )}ge;
    return $html;
}

# _highlight_tag_markup($open, $tag, $attrs, $close)
# Highlights a single escaped markup tag without changing surrounding layout.
# Input: escaped opening token, tag name, attribute text, and closing token.
# Output: highlighted HTML fragment.
sub _highlight_tag_markup {
    my ( $self, $open, $tag, $attrs, $close ) = @_;
    $attrs =~ s{([A-Za-z_:][-A-Za-z0-9_:.]*)(\s*=\s*)(&quot;.*?&quot;|'.*?'|[^\s>]+)}
             {my ( $name, $eq, $value ) = ( $1, $2, $3 );
              my $value_class = $name eq 'style' ? 'tok-value tok-css' : $name =~ /^on/ ? 'tok-value tok-js' : 'tok-value';
              qq{<span class="tok-attr">$name</span>$eq<span class="$value_class">$value</span>}}ge;
    return qq{<span class="tok-tag">$open$tag</span>$attrs<span class="tok-tag">$close</span>};
}

# _highlight_css_text($text)
# Highlights CSS-like text inside HTML style blocks or style attributes.
# Input: raw CSS text fragment.
# Output: highlighted HTML fragment.
sub _highlight_css_text {
    my ( $self, $text ) = @_;
    my $helper = ref($self) || __PACKAGE__;
    my $css = _escape_html($text);
    my @tokens;
    $css =~ s{(/\*[\s\S]*?\*/)}{$helper->_highlight_store_token( \@tokens, qq{<span class="tok-comment">$1</span>} )}ge;
    $css =~ s!([.\#]?[A-Za-z_-][A-Za-z0-9_-]*)(\s*\{)!$helper->_highlight_store_token( \@tokens, qq{<span class="tok-css">$1</span>} ) . $2!ge;
    $css =~ s!([A-Za-z-]+)(\s*:)!$helper->_highlight_store_token( \@tokens, qq{<span class="tok-attr">$1</span>} ) . $2!ge;
    $css =~ s!(:\s*)([^;\}\{]+)!$1 . $helper->_highlight_store_token( \@tokens, qq{<span class="tok-value tok-css">$2</span>} )!ge;
    return $helper->_highlight_restore_tokens( $css, \@tokens );
}

# _highlight_js_text($text)
# Highlights JavaScript-like text inside HTML script blocks.
# Input: raw JavaScript text fragment.
# Output: highlighted HTML fragment.
sub _highlight_js_text {
    my ( $self, $text ) = @_;
    my $helper = ref($self) || __PACKAGE__;
    my $js = _escape_html($text);
    my @tokens;
    $js =~ s{(//[^\n]*)}{$helper->_highlight_store_token( \@tokens, qq{<span class="tok-comment">$1</span>} )}ge;
    $js =~ s{('(?:\\.|[^'])*'|&quot;(?:\\.|[^&])*?&quot;)}{$helper->_highlight_store_token( \@tokens, qq{<span class="tok-string">$1</span>} )}ge;
    $js =~ s{\b(const|let|var|function|return|if|else|for|while|class|new|await|async|try|catch|throw)\b}{$helper->_highlight_store_token( \@tokens, qq{<span class="tok-js">$1</span>} )}ge;
    return $helper->_highlight_restore_tokens( $js, \@tokens );
}

# _highlight_perl_text($text)
# Highlights Perl-like text inside CODE sections.
# Input: raw Perl text fragment.
# Output: highlighted HTML fragment.
sub _highlight_perl_text {
    my ( $self, $text ) = @_;
    my $helper = ref($self) || __PACKAGE__;
    my $perl = _escape_html($text);
    my @tokens;
    $perl =~ s{(\[%[\s\S]*?%\])}{$helper->_highlight_store_token( \@tokens, qq{<span class="tok-note">$1</span>} )}ge;
    my $comment = '';
    if ( $perl =~ /\A(.*?)(\s\#.*|\#.*)\z/ ) {
        $perl = $1;
        $comment = $helper->_highlight_store_token( \@tokens, qq{<span class="tok-comment">$2</span>} );
    }
    $perl =~ s{('(?:\\.|[^'])*'|&quot;(?:\\.|[^&])*?&quot;)}{$helper->_highlight_store_token( \@tokens, qq{<span class="tok-string">$1</span>} )}ge;
    $perl =~ s{\b(my|sub|return|if|elsif|else|for|foreach|while|last|next|die|print|use|local|our|state|undef)\b}{$helper->_highlight_store_token( \@tokens, qq{<span class="tok-perl-keyword">$1</span>} )}ge;
    $perl =~ s{([$@%][A-Za-z_][A-Za-z0-9_]*)}{$helper->_highlight_store_token( \@tokens, qq{<span class="tok-perl-var">$1</span>} )}ge;
    return $helper->_highlight_restore_tokens( $perl . $comment, \@tokens );
}

# _highlight_store_token($tokens, $html)
# Replaces one rendered highlight fragment with a placeholder so later regex passes do not mutate inserted markup.
# Input: token array reference and rendered HTML fragment string.
# Output: placeholder marker string.
sub _highlight_store_token {
    my ( $self, $tokens, $html ) = @_;
    push @{$tokens}, $html;
    return sprintf "\x1EHL%d\x1E", scalar( @{$tokens} ) - 1;
}

# _highlight_restore_tokens($text, $tokens)
# Restores placeholder-protected highlight fragments after all regex passes finish.
# Input: placeholder-bearing text string and token array reference.
# Output: highlighted HTML string.
sub _highlight_restore_tokens {
    my ( $self, $text, $tokens ) = @_;
    return $text if ref($tokens) ne 'ARRAY' || !@{$tokens};
    $text =~ s/\x1EHL(\d+)\x1E/( defined $tokens->[$1] ? $tokens->[$1] : '' )/ge;
    return $text;
}

# _render_page_html($page, $mode)
# Renders the browser page view and action URLs for a page.
# Input: page document object and mode string.
# Output: HTML string.
sub _render_page_html {
    my ( $self, $page, $mode ) = @_;
    $page->with_mode( $mode || 'render' );
    my $request_context = $page->{meta}{request_context} || {};
    my $current_page = $self->_effective_current_page($page);
    my $transient_allowed = _transient_url_tokens_allowed();
    my %action_urls;
    for my $action ( @{ $page->as_hash->{actions} || [] } ) {
        next if ref($action) ne 'HASH' || !$action->{id};
        my $saved_action_url = $self->_saved_page_href( $page->id // '' );
        $saved_action_url .= '/action/' . uri_escape( _utf8_bytes( $action->{id} ) ) if $saved_action_url ne '';
        my $atoken = $self->{actions}
          ? $self->{actions}->encode_action_payload(
              action => $action,
              page   => $page,
              source => $page->{meta}{source_kind} || 'saved',
            )
          : undef;
        $action_urls{ $action->{id} } = $atoken
          ? ( $transient_allowed ? '/action?atoken=' . URI::Escape::uri_escape($atoken) : $saved_action_url )
          : $saved_action_url;
    }
    my $source_kind = $page->{meta}{source_kind} || '';
    my $is_saved = $source_kind eq 'saved';
    my $is_transient = $source_kind eq 'transient';
    my $urls = $self->_page_route_urls($page);
    my $page_url = $urls->{page_url} || '';
    my $runtime_context = {
        params       => { %{ $page->{state} || {} } },
        current_page => $current_page,
    };
    return $page->render_html(
        action_urls => \%action_urls,
        page_url    => $page_url,
        chrome_html => $self->_top_chrome_html(
            $page,
            {
                edit   => ( $is_transient && $transient_allowed ) ? '/?token=' . $self->{pages}->encode_page($page) : ( $urls->{edit} || '' ),
                render => ( $is_transient && $transient_allowed ) ? '/?mode=render&token=' . $self->{pages}->encode_page($page) : ( $urls->{render} || '' ),
                source => ( $is_transient && $transient_allowed ) ? '/?token=' . $self->{pages}->encode_page($page) : ( $urls->{source} || '' ),
            },
        ),
        nav_html => $self->_nav_items_html(
            page            => $page,
            runtime_context => $runtime_context,
        ),
    );
}

# _effective_current_page($page)
# Resolves the logical page path used by nav fragments and runtime template context.
# Input: page document object.
# Output: request path string, preferring the saved bookmark route for transient play of named bookmarks.
sub _effective_current_page {
    my ( $self, $page ) = @_;
    my $request_context = $page->{meta}{request_context} || {};
    my $request_path = $request_context->{path} || '';
    my $page_id = $page->id // '';

    return $self->_saved_page_url($page_id)
      if $request_path eq '/'
      && $page_id ne ''
      && ( $page->{meta}{source_kind} || '' ) eq 'transient';

    return $request_path;
}

# _nav_items_html(%args)
# Renders saved nav/*.tt bookmark fragments between page chrome and body,
# skipping runtime preparation only for literal raw fragments with no TT opener
# and no CODE blocks; dynamic fragments retain normal request-context handling.
# Input: page document object and runtime context hash reference.
# Output: HTML fragment string in a product-owned wrapper marked for print CSS.
sub _nav_items_html {
    my ( $self, %args ) = @_;
    my $page = $args{page} || return '';
    my $page_id = $page->id // '';
    return '' if $page_id =~ m{\Anav/};
    return '' if ( $page->{meta}{skill_route_id} || '' ) =~ m{\Anav/};

    my $paths = $self->{pages}{paths} || return '';
    my @roots = $paths->can('dashboards_layers') ? $paths->dashboards_layers : $paths->dashboards_roots;
    my $runtime_context = $args{runtime_context} || {};
    my $items_html = '';
    my $current_page = $runtime_context->{current_page} || '';
    my $use_direct_nav_loader = blessed( $self->{pages} ) && $self->{pages}->can('load_nav_fragment')
      && ( !blessed( $self->{resolver} ) || $self->{resolver}->isa('Developer::Dashboard::PageResolver') );
    my $saved_nav_state = $self->_saved_nav_items_snapshot_state( \@roots );
    if ( $saved_nav_state->{hit} ) {
        $items_html .= $saved_nav_state->{html} if $saved_nav_state->{html} ne '';
    }
    else {
        my $nav_ids = $self->_nav_ids_for_roots( \@roots );
        my ( $saved_html, $saved_nav_cacheable );
        $saved_html = '';
        $saved_nav_cacheable = 1;
        for my $nav_id ( @{$nav_ids} ) {
            my $nav_entry;
            if ($use_direct_nav_loader) {
                my $nav_root = $self->_nav_root_for_id($nav_id);
                $nav_entry = eval {
                    defined $nav_root
                      ? $self->{pages}->load_nav_fragment( $nav_id, root => $nav_root )
                      : $self->{pages}->load_nav_fragment($nav_id);
                };
                if ( !$nav_entry ) {
                    next if $@ =~ /Instruction document did not contain any sections/;
                    if ( $@ =~ /\AInvalid (?:page|nav fragment) id/ ) {
                        # Issue 655: discovery already skips an id no
                        # page can carry, so this is the race or a
                        # caller-supplied inventory. One legacy file
                        # must never re-die into every render.
                        warn 'Skipping invalid nav entry '
                          . _loggable_nav_entry($nav_id)
                          . ": invalid page id, file left untouched\n";
                        next;
                    }
                    die $@ if $@;
                    $saved_nav_cacheable = 0;
                    $nav_entry = eval { $self->_load_named_page($nav_id) };
                    next if !$nav_entry;
                    $nav_entry = { kind => 'page', page => $nav_entry };
                }
            }
            else {
                $saved_nav_cacheable = 0;
                my $nav_page = eval { $self->_load_named_page($nav_id) };
                next if !$nav_page;
                $nav_entry = { kind => 'page', page => $nav_page };
            }

            if ( $nav_entry->{kind} eq 'literal' ) {
                $saved_html .= qq{<li data-nav-id="} . _escape_html_attr( _utf8_text($nav_id) ) . qq{">}
                  . $nav_entry->{body} . '</li>';
                next;
            }

            my $nav_page = $nav_entry->{page};
            next if !$nav_page;
            $saved_nav_cacheable = 0;
            my $raw_body = $nav_page->{layout}{body};
            my $codes = $nav_page->{meta}{codes};
            my $literal_raw_nav = $self->_is_literal_raw_nav(
                source_format => $nav_page->{meta}{source_format},
                body          => $raw_body,
                codes         => $codes,
            );
            if ( !$literal_raw_nav ) {
                $nav_page->{meta}{raw_instruction} = $nav_page->canonical_instruction;
                $nav_page = $self->{runtime}->prepare_page(
                    page            => $self->_page_with_runtime_state(
                        $nav_page,
                        query_params => $runtime_context->{params} || {},
                        body_params  => {},
                        path         => $self->_saved_page_url($page_id),
                        remote_addr  => $self->{_current_request_context}{remote_addr},
                        headers      => { host => $self->{_current_request_context}{host} || '' },
                    ),
                    source          => $nav_page->{meta}{source_kind} || 'saved',
                    params_are_state => 1,
                    runtime_context => {
                        %{ $runtime_context },
                        current_page => $current_page,
                    },
                );
            }
            my $fragment = $self->_page_fragment_html($nav_page);
            next if $fragment eq '';
            $saved_html .= qq{<li data-nav-id="} . _escape_html_attr( _utf8_text($nav_id) ) . qq{">$fragment</li>};
        }
        $items_html .= $saved_html if $saved_html ne '';
        $self->_store_saved_nav_items_snapshot( $saved_nav_state, $saved_html )
          if $saved_nav_cacheable;
    }

    my $dispatcher = $self->_skill_dispatcher;
    my $literal_skill_nav_items = $dispatcher->all_skill_nav_literal_items_html( sub { _escape_html_attr( _utf8_text( $_[0] ) ) } );
    if ( defined $literal_skill_nav_items ) {
        $items_html .= $literal_skill_nav_items if $literal_skill_nav_items ne '';
    }
    else {
      for my $nav_page ( @{ $dispatcher->all_skill_nav_pages || [] } ) {
        my $literal_raw_nav = $self->_is_literal_raw_nav(
            source_format => $nav_page->{meta}{source_format},
            body          => $nav_page->{layout}{body},
            codes         => $nav_page->{meta}{codes},
        );
        if ( !$literal_raw_nav ) {
            $nav_page->{meta}{raw_instruction} = $nav_page->canonical_instruction;
            $nav_page = $self->{runtime}->prepare_page(
                page            => $self->_page_with_runtime_state(
                    $nav_page,
                    query_params => $runtime_context->{params} || {},
                    body_params  => {},
                    path         => $self->_saved_page_url($page_id),
                    remote_addr  => $self->{_current_request_context}{remote_addr},
                    headers      => { host => $self->{_current_request_context}{host} || '' },
                ),
                source          => 'skill',
                params_are_state => 1,
                runtime_context => {
                    %{ $runtime_context },
                    current_page => $current_page,
                },
            );
        }
        my $nav_id = $nav_page->id // '';
        my $fragment = $self->_page_fragment_html($nav_page);
        next if $fragment eq '';
        $items_html .= qq{<li data-nav-id="} . _escape_html_attr( _utf8_text($nav_id) ) . qq{">$fragment</li>};
      }
    }

    return '' if $items_html eq '';
    return qq{<section class="dashboard-nav-items" data-dd-print-owned="navigation"><ul>} . $items_html . qq{</ul></section>};
}

# _saved_nav_items_snapshot_state($dashboards_roots)
# Validates a cached static saved-nav HTML snapshot or configures a native
# watcher before the caller reads the current layered nav files.
# Input: ordered dashboard-root array reference.
# Output: state hash containing either a fresh HTML hit or cacheable watcher
#         metadata; unsupported watchers return a non-cacheable state.
sub _saved_nav_items_snapshot_state {
    my ( $self, $roots ) = @_;
    die 'Saved nav roots must be an array reference' if ref($roots) ne 'ARRAY';
    return { cacheable => 0 }
      if grep { !defined $_ || ref($_) || $_ eq '' } @{$roots};
    my $signature = json_encode( { roots => $roots } );
    my $cache = $self->{_saved_nav_items_snapshot};
    my $watcher = $self->{_saved_nav_items_watcher};
    my $watch_signature = $self->{_saved_nav_watch_signature};
    if ( ref($watcher) && defined $watch_signature
        && $watch_signature eq $signature && $watcher->unchanged($signature) )
    {
        if ( ref($cache) eq 'HASH' && defined $cache->{signature}
            && $cache->{signature} eq $signature
            && defined $cache->{html} && !ref( $cache->{html} ) )
        {
            return { hit => 1, html => $cache->{html}, signature => $signature };
        }
        return { cacheable => 1, signature => $signature };
    }
    if ( ref($watcher) && defined $watch_signature ) {
        $self->_saved_nav_items_handle_watch_error($watcher)
          if $watcher->can('last_error') && defined $watcher->last_error;
    }
    delete $self->{_saved_nav_items_snapshot};
    delete $self->{_nav_ids_cache};

    $watcher = $self->_saved_nav_items_watcher;
    return { cacheable => 0 } if !$watcher;
    my @watch_paths = $self->_saved_nav_items_watch_paths($roots);
    return { cacheable => 0 } if !@watch_paths;
    if ( !$watcher->configure( $signature, \@watch_paths ) ) {
        my $error = $watcher->can('last_error') ? $watcher->last_error : undef;
        if ( defined $error && $error ne '' ) {
            $self->_saved_nav_items_handle_watch_error($watcher);
        }
        else {
            warn "Saved nav snapshot watch setup failed: unknown watcher error\n";
        }
        return { cacheable => 0 };
    }
    $self->{_saved_nav_watch_signature} = $signature;
    return { cacheable => 1, signature => $signature };
}

# _saved_nav_items_watcher()
# Lazily constructs the optional native watcher used to validate cached saved-nav HTML.
# Loads the module by its canonical package name with the application library
# root temporarily first in @INC because a request may change the current
# directory before this first watcher access.
# Input: none.
# Output: watcher object, or undef when no native backend is available.
sub _saved_nav_items_watcher {
    my ($self) = @_;
    return $self->{_saved_nav_items_watcher}
      if ref( $self->{_saved_nav_items_watcher} );
    return if $self->{_saved_nav_items_watcher_unavailable};
    if ( !$INC{'Developer/Dashboard/IndicatorStore/Watch.pm'}
        && !Developer::Dashboard::IndicatorStore::Watch->can('new') )
    {
        my $library_root = dirname( dirname( dirname($MODULE_SOURCE_PATH) ) );
        local @INC = ( $library_root, @INC );
        require Developer::Dashboard::IndicatorStore::Watch;
    }
    my $watcher = Developer::Dashboard::IndicatorStore::Watch->new;
    if ( !$watcher ) {
        $self->{_saved_nav_items_watcher_unavailable} = 1;
        return;
    }
    $self->{_saved_nav_items_watcher} = $watcher;
    return $watcher;
}

# _saved_nav_items_watch_paths($dashboards_roots)
# Builds a bounded watch set for nav directories and their nearest existing
# parents so edits and namespace changes invalidate a static saved-nav snapshot.
# Input: ordered dashboard-root array reference.
# Output: sorted unique existing directory paths.
sub _saved_nav_items_watch_paths {
    my ( $self, $roots ) = @_;
    my $paths = $self->{pages};
    $paths = $paths->{paths} if ref($paths) eq 'Developer::Dashboard::PageStore';
    my @boundaries = grep { defined $_ && !ref($_) && $_ ne '' }
      ( blessed($paths) && $paths->can('home') ? $paths->home : (),
        blessed($paths) && $paths->can('current_project_root') ? $paths->current_project_root : () );
    my @directories;
    for my $root ( @{$roots} ) {
        for my $target ( File::Spec->catdir( $root, 'nav' ) ) {
            my $directory = $target;
            next if !_ancestor_walk_examinable($directory);
            while ( !-d $directory ) {
                last if _ancestor_walk_at_bound($directory);
                my $parent = dirname($directory);
                last if $parent eq $directory;
                $directory = $parent;
            }
            while ( -d $directory ) {
                push @directories, $directory;
                my $at_boundary = grep { $_ eq $directory } @boundaries;
                if ( !$at_boundary && blessed($paths) && $paths->can('_same_or_descendant_path') ) {
                    $at_boundary = grep {
                        $paths->_same_or_descendant_path( $directory, $_ )
                          && $paths->_same_or_descendant_path( $_, $directory )
                    } @boundaries;
                }
                last if $at_boundary;
                last if _ancestor_walk_at_bound($directory);
                my $parent = dirname($directory);
                last if $parent eq $directory;
                $directory = $parent;
            }
        }
    }
    push @directories, grep { defined } map { _ancestor_walk_at_bound($_) ? undef : dirname($_) } @boundaries;
    my %seen;
    return sort grep { !$seen{$_}++ } @directories;
}

# _store_saved_nav_items_snapshot($state, $html)
# Retains a bounded assembled saved-nav fragment only if the watched roots
# remained event-free while the caller loaded every fragment.
# Input: cacheable state returned by _saved_nav_items_snapshot_state and HTML scalar.
# Output: true on a stored snapshot or false when the watch changed or size limit was exceeded.
sub _store_saved_nav_items_snapshot {
    my ( $self, $state, $html ) = @_;
    return 0 if ref($state) ne 'HASH' || !$state->{cacheable};
    die 'Saved nav snapshot HTML must be a scalar' if !defined $html || ref($html);
    return 0 if bytes::length($html) > 8_388_608;
    my $watcher = $self->{_saved_nav_items_watcher};
    return 0 if !ref($watcher);
    my $unchanged = $watcher->unchanged( $state->{signature} );
    if ( !$unchanged ) {
        $self->_saved_nav_items_handle_watch_error($watcher)
          if $watcher->can('last_error') && defined $watcher->last_error;
        return 0;
    }
    $self->{_saved_nav_items_snapshot} = {
        signature => $state->{signature},
        html      => $html,
    };
    return 1;
}

# _saved_nav_items_handle_watch_error($watcher)
# Disables a saved-nav watcher after a visible backend failure and releases its resources.
# Input: watcher object reporting a last_error method.
# Output: no value; failure diagnostics are written to STDERR.
sub _saved_nav_items_handle_watch_error {
    my ( $self, $watcher ) = @_;
    return if !ref($watcher);
    my $last_error = $watcher->can('last_error');
    return if !$last_error;
    my $error = $last_error->($watcher);
    return if !defined $error || $error eq '';
    warn "Saved nav snapshot watch disabled: $error\n";
    if ( !$watcher->close ) {
        my $close_error = $last_error->($watcher);
        $close_error = 'unknown close failure' if !defined $close_error || $close_error eq '';
        warn "Saved nav snapshot watcher close failed: $close_error\n";
    }
    delete $self->{_saved_nav_items_watcher};
    delete $self->{_saved_nav_watch_signature};
    $self->{_saved_nav_items_watcher_unavailable} = 1;
    delete $self->{_saved_nav_items_snapshot};
    return;
}

# _nav_ids_for_roots($dashboards_roots)
# Returns the ordered, de-duplicated saved navigation ids for dashboard layers.
# It reuses only the filename inventory while each nav directory's high-resolution
# identity, timestamps and child entry names are unchanged; page contents are still loaded fresh.
# Input: array reference of dashboard roots in lookup order.
# Output: array reference of sorted nav/*.tt ids.
sub _nav_ids_for_roots {
    my ( $self, $dashboards_roots ) = @_;
    return [] if ref($dashboards_roots) ne 'ARRAY';

    my @signature;
    for my $dashboards_root ( @{$dashboards_roots} ) {
        next if !defined $dashboards_root || $dashboards_root eq '';
        my $nav_root = File::Spec->catdir( $dashboards_root, 'nav' );
        if ( !-d $nav_root ) {
            push @signature, $nav_root, 'missing';
            next;
        }
        my @stat = Time::HiRes::stat($nav_root);
        die "Unable to inspect saved navigation directory '$nav_root': $!\n" if !@stat;
        push @signature, $nav_root, @stat[ 0, 1, 2, 4, 5, 7, 9, 10 ];
        # Directory timestamps move coarsely on Windows: a file added in the
        # same tick leaves the stat identity unchanged, so the cached ids
        # went stale. Fold the sorted child entry names into the signature
        # so an add, removal or rename invalidates it even when the
        # directory timestamp does not move. This reads the directory
        # directly rather than through the scan helpers below: the helpers
        # are the scan's own path and their test doubles count attempts, so
        # going through them here would double-count an unopenable
        # directory. A read or close failure is reported here with the
        # same message the scan uses, rather than silently producing an
        # empty child list. An unreadable directory keeps its stat-only
        # signature; the scan below handles it as before. As in the scan:
        # readdir does not clear $! on success, so $! is zeroed first.
        if ( opendir my $dh, $nav_root ) {
            $! = 0;
            my @children = sort grep { $_ ne '.' && $_ ne '..' } readdir $dh;
            die "Unable to read saved navigation directory '$nav_root': $!\n" if $!;
            closedir $dh or die "Unable to close saved navigation directory '$nav_root': $!\n";
            push @signature, @children;
        }
    }
    my $signature = join "\0", @signature;
    my $cached = $self->{_nav_ids_cache};
    if ( ref($cached) eq 'HASH' && defined $cached->{signature} && $cached->{signature} eq $signature
        && ref( $cached->{ids} ) eq 'ARRAY' )
    {
        return [ @{ $cached->{ids} } ];
    }

    my ( $ids, $cacheable, $root_by_id ) = $self->_scan_nav_directory_ids($dashboards_roots);
    $self->{_nav_ids_cache} = {
        signature  => $signature,
        ids        => [ @{$ids} ],
        root_by_id => { %{ $root_by_id || {} } },
    } if $cacheable;
    return $ids;
}

# _nav_root_for_id($id)
# Returns the deepest configured dashboard layer supplying a saved nav id,
# matching the existing saved-page lookup precedence.
# Input: nav/<name>.tt id from the cached layered directory scan.
# Output: configured dashboards root string, or undef when the cache lacks provenance.
sub _nav_root_for_id {
    my ( $self, $id ) = @_;
    my $cached = $self->{_nav_ids_cache};
    return if ref($cached) ne 'HASH' || ref( $cached->{root_by_id} ) ne 'HASH';
    return $cached->{root_by_id}{$id};
}

# _loggable_nav_entry($entry)
# Spells one discovered nav name for a log line: printable ASCII
# stands, every other byte becomes \xXX, so an undecodable or
# control-byte filename is named exactly without putting raw
# controls or broken UTF-8 into the log.
# Input: entry name, bytes or text.
# Output: printable ASCII string.
sub _loggable_nav_entry {
    my ($entry) = @_;
    my $bytes = _utf8_bytes( defined $entry ? $entry : '' );
    $bytes =~ s/([^\x20-\x7e])/sprintf '\\x%02X', ord $1/ge;
    return $bytes;
}

# _nav_id_is_loadable($nav_id)
# Judges one discovered nav id by the page store's own id rule
# when the store stands, so discovery and load can never drift:
# an undecodable Latin-1 name, a control byte, or a spelling
# whose decode traverses is no page id at all. Without a store
# the same classes are judged here.
# Input: nav/<name>.tt id in filename bytes.
# Output: true when the id may be loaded, false otherwise.
sub _nav_id_is_loadable {
    my ( $self, $nav_id ) = @_;
    my $pages = $self->{pages};
    if ( blessed($pages) && $pages->can('_validated_page_id') ) {
        return defined eval { $pages->_validated_page_id($nav_id) } ? 1 : 0;
    }
    return 0 if $nav_id =~ /[\x00-\x1f\x7f]/;
    return 0
      if $nav_id =~ /[^\x00-\x7f]/
      && !defined eval { decode( 'UTF-8', $nav_id, FB_CROAK | LEAVE_SRC ) };
    return 1;
}

# _nav_id_is_non_nfc($nav_id)
# Judges whether a loadable discovered nav id stands on disk
# under a spelling other than its NFC name. The page store's
# own validation composes NFC first and refuses the edge and
# prefix spellings a filename in nav/ cannot carry past it, so
# a valid id that comes back different differs by composition
# alone. Without a store nothing is judged here.
# Input: nav/<name>.tt id in filename bytes.
# Output: true when the standing name is not the NFC name.
sub _nav_id_is_non_nfc {
    my ( $self, $nav_id ) = @_;
    my $pages = $self->{pages};
    return 0 if !( blessed($pages) && $pages->can('_validated_page_id') );
    my $canonical = eval { $pages->_validated_page_id($nav_id) };
    return defined $canonical && $canonical ne $nav_id ? 1 : 0;
}

# _scan_nav_directory_ids($dashboards_roots)
# Scans each available layered nav directory and returns its sorted .tt ids.
# Input: array reference of dashboard roots in lookup order.
# Output: array reference of de-duplicated ids, a cacheable boolean, and a map
# from id to its deepest supplying root. An unreadable layer is skipped as
# before, but prevents caching an incomplete list.
sub _scan_nav_directory_ids {
    my ( $self, $dashboards_roots ) = @_;
    my ( %seen, %root_by_id, %named_non_nfc, @nav_ids );
    my $cacheable = 1;
    for my $dashboards_root ( @{$dashboards_roots} ) {
        next if !defined $dashboards_root || $dashboards_root eq '';
        my $nav_root = File::Spec->catdir( $dashboards_root, 'nav' );
        next if !-d $nav_root;
        my $dh = $self->_open_nav_directory($nav_root);
        if ( !$dh ) {
            $cacheable = 0;
            next;
        }
        $! = 0;
        my @entries = sort grep {
            $_ ne '.' && $_ ne '..'
              && $_ =~ /\.tt\z/
              && -f File::Spec->catfile( $nav_root, $_ )
        } $self->_read_nav_directory_entries( $dh, $nav_root );
        $self->_close_nav_directory( $dh, $nav_root );
        for my $entry (@entries) {
            my $nav_id = 'nav/' . $entry;
            if ( !$self->_nav_id_is_loadable($nav_id) ) {
                # Issue 655: one legacy Latin-1 or control-byte
                # file used to be discovered here and re-die in
                # load, taking down every render. Skip it by
                # name with its reason, never delete, rename or
                # rewrite it; valid nav beside it renders as
                # before. The inventory signature carries the
                # child names, so the warning repeats only when
                # the directory changes.
                warn 'Skipping invalid nav entry '
                  . _loggable_nav_entry($entry)
                  . " in $nav_root: undecodable or invalid page id, file left untouched\n";
                next;
            }
            if ( $self->_nav_id_is_non_nfc($nav_id) ) {
                # Issue 661: a standing NFD nav is no page under
                # NFC everywhere - load composes the NFC name,
                # finds no such file, and the entry vanished
                # from every render without a word. Not served
                # under its NFD name, not renamed, migrated or
                # mutated, bytes whole; named in the log with
                # its reason in the 655 shape, once per render
                # discovery however many layers carry it. The
                # inventory signature carries the child names,
                # so the warning repeats only when the
                # directory changes. An NFC nav of the same word
                # beside it is a different entry and serves.
                warn 'Skipping non-NFC nav entry '
                  . _loggable_nav_entry($entry)
                  . " in $nav_root: not the NFC name, file left untouched\n"
                  if !$named_non_nfc{$nav_id}++;
                next;
            }
            if ( !$seen{$nav_id}++ ) {
                push @nav_ids, $nav_id;
            }
            $root_by_id{$nav_id} = $dashboards_root;
        }
    }
    return ( \@nav_ids, $cacheable, \%root_by_id );
}

# _open_nav_directory($path)
# Opens one saved navigation directory for enumeration.
# Input: nav directory path string.
# Output: open directory handle, or undef when the layer cannot be opened.
sub _open_nav_directory {
    my ( $self, $path ) = @_;
    opendir my $dh, $path or return;
    return $dh;
}

# _read_nav_directory_entries($handle, $path)
# Reads all names from an open saved navigation directory and checks read errors.
# Input: directory handle and its path for diagnostics.
# Output: list of directory entry names.
sub _read_nav_directory_entries {
    my ( $self, $dh, $path ) = @_;
    my @entries = readdir $dh;
    die "Unable to read saved navigation directory '$path': $!\n" if $!;
    return @entries;
}

# _close_nav_directory($handle, $path)
# Closes one saved navigation directory and reports close failures.
# Input: directory handle and its path for diagnostics.
# Output: true on success, or a clear exception on failure.
sub _close_nav_directory {
    my ( $self, $dh, $path ) = @_;
    closedir $dh or die "Unable to close saved navigation directory '$path': $!\n";
    return 1;
}

# _is_literal_raw_nav(%args)
# Determines whether a raw navigation fragment can skip request-time template
# and CODE preparation without changing the rendered fragment.
# Input: source_format, body, and optional codes array reference.
# Output: true only for a raw-nav-tt scalar body with no TT opener and no code blocks.
sub _is_literal_raw_nav {
    my ( $self, %args ) = @_;
    return 0 if ( $args{source_format} || '' ) ne 'raw-nav-tt';

    my $body = $args{body};
    return 0 if !defined $body;
    return 0 if ref $body;
    return 0 if index( $body, '[%' ) >= 0;

    my $codes = $args{codes};
    if ( ref($codes) eq 'ARRAY' ) {
        return 0 if @{$codes};
    }

    return 1;
}

# _page_fragment_html($page)
# Builds a body-level HTML fragment from a prepared page document.
# Input: prepared page document object.
# Output: HTML fragment string.
sub _page_fragment_html {
    my ( $self, $page ) = @_;
    return '' if !$page;

    my $fragment = defined $page->{layout}{body} ? $page->{layout}{body} : '';

    for my $chunk ( @{ $page->{meta}{runtime_outputs} || [] } ) {
        next if !defined $chunk || ref($chunk);
        $fragment .= $chunk;
    }
    for my $chunk ( @{ $page->{meta}{runtime_errors} || [] } ) {
        next if !defined $chunk || ref($chunk);
        $fragment .= qq{<pre class="runtime-error">} . _escape_html($chunk) . qq{</pre>\n};
    }

    return $fragment;
}

# _action_response(%args)
# Executes a named page action and converts the result into an HTTP response.
# Input: page object, action id, source classification, and params.
# Output: response array reference.
sub _action_response {
    my ( $self, %args ) = @_;
    return [ 501, 'text/plain; charset=utf-8', "Action runner is not configured\n" ] if !$self->{actions};
    my $page = $args{page};
    my $id   = $args{id} // '';
    my ($action) = grep { ref($_) eq 'HASH' && ( $_->{id} // '' ) eq $id } @{ $page->as_hash->{actions} || [] };
    return [ 404, 'text/plain; charset=utf-8', "Action not found\n" ] if !$action;

    my $result = eval {
        $self->{actions}->run_page_action(
            action => $action,
            page   => $page,
            params => _handler_params( $args{params} ),
            source => $args{source} || 'saved',
        );
    };
    if ($@) {
        return [ 403, 'text/plain; charset=utf-8', "$@" ];
    }
    if ( ref($result) eq 'HASH' && exists $result->{body} ) {
        return [ 200, $result->{content_type} || 'text/plain; charset=utf-8', $result->{body} ];
    }
    return [ 200, 'application/json; charset=utf-8', json_encode($result) ];
}

# _encoded_action_response(%args)
# Executes an encoded action payload and converts it into an HTTP response.
# Input: encoded action token and params hash reference.
# Output: response array reference.
sub _encoded_action_response {
    my ( $self, %args ) = @_;
    return [ 501, 'text/plain; charset=utf-8', "Action runner is not configured\n" ] if !$self->{actions};
    my $result = eval {
        $self->{actions}->run_encoded_action(
            token  => $args{token},
            params => _handler_params( $args{params} ),
        );
    };
    if ($@) {
        return [ 403, 'text/plain; charset=utf-8', "$@" ];
    }
    if ( ref($result) eq 'HASH' && exists $result->{body} ) {
        return [ 200, $result->{content_type} || 'text/plain; charset=utf-8', $result->{body} ];
    }
    return [ 200, 'application/json; charset=utf-8', json_encode($result) ];
}

# _load_named_page($id)
# Loads a page using the resolver when present or the page store otherwise.
# Input: page id string.
# Output: page document object.
sub _load_named_page {
    my ( $self, $id ) = @_;
    my $snapshot_state;
    my $can_watch_saved_nav = !$self->{resolver}
      && blessed( $self->{pages} )
      && $self->{pages}->can('load_saved_page')
      && ref( $self->{pages}{paths} );
    if ($can_watch_saved_nav) {
        my $paths = $self->{pages}{paths};
        if ( $paths->can('dashboards_layers') ) {
            my @roots = $paths->dashboards_layers;
            $snapshot_state = $self->_saved_nav_items_snapshot_state( \@roots );
        }
    }
    my $page = eval {
        $self->{resolver}
          ? $self->{resolver}->load_named_page($id)
          : $self->{pages}->load_saved_page($id);
    };
    return $page if defined $page;
    # Legacy saved-url bookmarks are intentionally not instruction documents.
    # Let the caller's raw-entry forwarding path handle them instead of leaking
    # PageDocument's parser error to the user.
    return if $@ =~ /Instruction document did not contain any sections/;
    die $@ if $@;
    return;
}

# Issue 625: the saved bookmarks one request has already
# forwarded through, by canonical page identity. Dynamically
# localised at the first internal forward, so it rides every
# nested dispatch in that request, whatever road it takes,
# and unwinds with it; no request ever sees another's chain.
our $BOOKMARK_FORWARD_CHAIN;

# _legacy_app_response(%args)
# Loads an older /app/<name> resource as either a bookmark page or saved URL forward.
# Input: bookmark id and request metadata.
# Output: response array reference.
sub _legacy_app_response {
    my ( $self, %args ) = @_;
    my $id = $args{id};
    die 'Missing app id' if !defined $id || $id eq '';
    my $parsed = eval { $self->_load_named_page($id) };
    if ($parsed) {
        $parsed = $self->_page_with_runtime_state(
            $parsed,
            query_params => $args{query_params} || {},
            body_params  => $args{body_params}  || {},
            path         => '/app/' . $id,
            remote_addr  => $args{remote_addr},
            headers      => $args{headers},
        );
        $parsed = $self->{runtime}->prepare_page(
            page            => $parsed,
            # Issue 864, PR 879 item (f): the page's own
            # recorded source kind governs, never a hard-coded
            # 'saved' - a provider page loaded by this route
            # was prepared as saved, so its CODE ran ungated
            # and its PERL blocks executed with the flag off.
            source          => ( $parsed->{meta} || {} )->{source_kind} || 'saved',
            # Issue 863: HEAD is a safe method, so a HEAD on a
            # saved page renders it without executing its CODE;
            # the side effects belong to the GET road alone.
            skip_code_blocks => ( ( $args{method} || 'GET' ) eq 'HEAD' ? 1 : 0 ),
            # Issue 657: the request the template state already
            # merged, body over query; prepare_page strips the
            # transient keys, so saved and provider CODE sees
            # the ordinary pairs exact.
            runtime_context => { params => { %{ $args{query_params} || {} }, %{ $args{body_params} || {} } } },
        );
        return [ 200, 'text/html; charset=utf-8', $self->_render_page_html( $parsed, 'render' ) ];
    }

    my $raw = eval { $self->{pages}->read_saved_entry($id) };
    if ( !defined $raw ) {
        my $skill_response = $self->_skill_app_fallback_response( id => $id, %args );
        return $skill_response if $skill_response;
        return $self->_missing_named_page_response($id);
    }
    my $target = _trim($raw);
    my $uri = URI->new($target);
    # A scheme-relative //host/path target parses as URI::_generic, which has no
    # host() or port(); read the authority from an http: copy of the same target.
    my $scheme_relative = !defined $uri->scheme && $target =~ m{\A//};
    my $authority_uri   = $scheme_relative ? URI->new("http:$target") : $uri;
    my $has_external_authority = ( defined $uri->scheme && $uri->scheme ne '' )
      || ( $scheme_relative && ( $authority_uri->host // '' ) ne '' );
    if ($has_external_authority) {
        my $scheme = lc( $uri->scheme || 'http' );
        return [ 400, 'text/plain; charset=utf-8', "Unsupported bookmark URL scheme\n" ]
          if $scheme ne 'http' && $scheme ne 'https';

        # Issue 864, D5: the local-token exception keys off the
        # dashboard's own configured web port, never $ENV{_PORT},
        # which nothing in the tree produces - an exported _PORT
        # must not silently enable the internal forward.
        my $port = $self->_web_settings->{port};
        $port = defined $port ? "$port" : '';
        my $is_local_token = $scheme eq 'http'
          && ( $authority_uri->host || '' ) eq '127.0.0.1'
          && $port ne ''
          && defined $authority_uri->port
          && $authority_uri->port eq $port
          && ( $authority_uri->query || '' ) =~ /(?:^|&)token=/;
        if ( !$is_local_token ) {
            return $self->_legacy_external_redirect_response(
                target    => $target,
                raw_query => $args{raw_query},
                params    => { %{ $args{query_params} || {} }, %{ $args{body_params} || {} } },
            );
        }
    }
    my $path = $uri->path;
    return [ 400, 'text/plain; charset=utf-8', "Invalid bookmark target\n" ] if !defined $path || $path eq '';
    # Issue 625: the one decode the server gives PATH_INFO,
    # supplied here because an internal forward never meets
    # the server. Path only, exactly once: the query beside
    # it keeps its own spellings, a double-encoded spelling
    # lands on the literal percent page, a malformed percent
    # stands literal, and bytes that are no UTF-8 or carry a
    # control are refused in fixed words, never dispatched.
    $path = eval { decode( 'UTF-8', uri_unescape($path), FB_CROAK | LEAVE_SRC ) };
    return [ 400, 'text/plain; charset=utf-8', "Invalid bookmark target\n" ]
      if !defined $path || $path =~ /[\x00-\x1f\x7f]/;
    # Issue 625: a raw bookmark forwards at most once in one
    # request. Its target path is fixed on disk, so meeting
    # the same bookmark again is a cycle by construction -
    # self, two entry, or a plain entry chaining into one -
    # and refusing it here bounds every chain by the saved
    # bookmarks standing, with no depth cap to swallow a
    # legitimate acyclic chain however long. Identity is the
    # canonical page id, decoded and NFC as it stands on
    # disk, never the raw spelling: an encoded or decomposed
    # spelling is the same bookmark, and a case spelling a
    # case-insensitive disk resolves to the same file repeats
    # exactly on its next hop, so it is caught there. Fixed
    # words, no target reflected, nothing written.
    local $BOOKMARK_FORWARD_CHAIN = $BOOKMARK_FORWARD_CHAIN || {};
    my $forward_identity = eval { $self->{pages}->canonical_page_id($id) };
    $forward_identity = $id if !defined $forward_identity || $forward_identity eq '';
    return [ 400, 'text/plain; charset=utf-8', "Bookmark cycle\n" ]
      if $BOOKMARK_FORWARD_CHAIN->{$forward_identity}++;
    my %bookmark_params = _parse_query( _strip_editor_markers( scalar( $uri->query // '' ) ) );
    # The raw query, markers stripped before it is parsed: parsed
    # first, a semicolon marker is already swallowed into a value
    # or swallowing the ordinary pair, and no hash delete can put
    # either right on the way through an internal bookmark.
    my %incoming_params = defined $args{raw_query} && $args{raw_query} ne ''
      ? _parse_query( _strip_editor_markers( $args{raw_query} ) )
      : %{ $args{query_params} || {} };
    my %forward_params = (
        %bookmark_params,
        %incoming_params,
        %{ $args{body_params}  || {} },
    );
    delete @forward_params{qw(dd_render dd_play dd_autosave dd_autosave_token dd_ack_nonces dd_ordering)};
    _resolve_legacy_selected_params(\%forward_params);
    # Issue 658: the merge above lets the body silently win, so
    # a mode the bookmark, the incoming query or the body
    # contradicts was gone before any judgement ran. Every mode
    # value from all three travels whole instead, repeated
    # pairs in the forwarded query, and the destination judges
    # them as it judges any duplicates: a skill page refuses a
    # contradicted or unknown mode 400 before execution in
    # either order, agreement stands, and a saved render route,
    # which reads no mode, renders exactly as it always has.
    # Set after the selected-params resolve, so no companion
    # field can collapse the evidence back to one value.
    my @forward_modes =
      map { ref($_) eq 'ARRAY' ? @{$_} : defined $_ ? ($_) : () }
      ( $bookmark_params{mode}, $incoming_params{mode}, ( $args{body_params} || {} )->{mode} );
    if (@forward_modes) { $forward_params{mode} = \@forward_modes }
    else                { delete $forward_params{mode} }
    my $query = _build_query( \%forward_params );
    return $self->dispatch_request(
        path        => $path,
        query       => $query,
        method      => 'GET',
        body        => '',
        remote_addr => $args{remote_addr},
        headers     => $args{headers} || {},
    );
}

# _strip_editor_markers($query)
# Issue 612: the one marker strip, in Codec, shared by the saved
# and skill redirect faces so no face splits a query its own way.
sub _strip_editor_markers { return strip_editor_markers(@_); }

# _legacy_external_redirect_response(%args)
# Redirects a saved bookmark whose target is an external HTTP(S) URL.
# Input: target URL, optional raw incoming query, and parsed request params.
# Output: HTTP 302 response with the saved URL and incoming query appended.
sub _legacy_external_redirect_response {
    my ( $self, %args ) = @_;
    my $target = $args{target} || '';
    return [ 400, 'text/plain; charset=utf-8', "Invalid bookmark target\n" ]
      if $target =~ /[\x00-\x1f\x7f]/;
    my $incoming = defined $args{raw_query} && $args{raw_query} ne ''
      ? $args{raw_query}
      : _build_query( $args{params} || {} );
    return [ 400, 'text/plain; charset=utf-8', "Invalid bookmark query\n" ]
      if $incoming =~ /[\x00-\x1f\x7f]/;
    $incoming = strip_transient_query($incoming);    # 657: nothing transient leaves
    # Issue 659: the fragment stands aside whole before any
    # query work. Everything from the first hash is fragment
    # text - a question mark or ampersand inside it is no
    # query - and incoming params are appended to the query
    # before it, never swallowed into it.
    my $fragment = '';
    if ( $target =~ /\A([^#]*)(#.*)\z/s ) {
        ( $target, $fragment ) = ( $1, $2 );
    }
    # The saved target's own query answers to the same rule, a
    # marker alone included; no marker leaves it byte for byte.
    if ( $target =~ /\A([^?]*)\?(.*)\z/s ) {
        my ( $base, $query ) = ( $1, strip_transient_query($2) );
        $target = $base . ( $query ne '' ? '?' . $query : '' );
    }
    if ( $incoming ne '' ) {
        $target .= ( $target =~ /\?/ ? '&' : '?' ) . $incoming;
    }
    $target .= $fragment;
    return [ 302, 'text/plain; charset=utf-8', "Redirecting\n", { Location => $target } ];
}

# _resolve_legacy_selected_params($params)
# Replaces legacy array-valued parameters with the element selected by their
# companion `name.selected.pos` field before forwarding a saved bookmark.
# Input: mutable hash reference of bookmark and request parameters.
# Output: none; the hash is updated in place.
sub _resolve_legacy_selected_params {
    my ($params) = @_;
    return if ref($params) ne 'HASH';
    for my $key ( keys %{$params} ) {
        next if $key !~ /\A(.+)\.selected\.pos\z/;
        my $name = $1;
        my $value = $params->{$name};
        next if ref($value) ne 'ARRAY';
        my $position = $params->{$key};
        next if !defined $position || $position !~ /\A\d+\z/;
        next if $position >= @{$value};
        $params->{$name} = $value->[$position];
    }
}

# _skill_app_fallback_response(%args)
# Attempts the /app/<skill> or /app/<skill>/<page> fallback before the blank saved-page editor opens.
# Input: unresolved app id plus normalized request metadata.
# Output: response array reference for a matched skill route, a 404 for missing namespaced skill routes, or undef when the id is not a skill route.
sub _skill_app_fallback_response {
    my ( $self, %args ) = @_;
    my $id = $args{id};
    return if !defined $id || $id eq '';
    my @segments = grep { $_ ne '' } split m{/+}, $id;
    return if !@segments;

    require Developer::Dashboard::SkillDispatcher;
    require Developer::Dashboard::SkillManager;
    my $dispatcher = Developer::Dashboard::SkillDispatcher->new( paths => $self->{pages} ? $self->{pages}{paths} : undef );
    my $manager = Developer::Dashboard::SkillManager->new( paths => $self->{pages} ? $self->{pages}{paths} : undef );
    my $installed_skill = $manager->get_skill_path( $segments[0], include_disabled => 1 );
    return defined $segments[1] ? [ 404, 'text/plain; charset=utf-8', "Not found\n" ] : undef if !$installed_skill;
    # A disabled skill is no skill: the enabled resolution
    # stands first, so a disabled nested skill never shadows a
    # dashboard its parent ships. Disabled is consulted only
    # where nothing enabled resolves, to 404 rather than open a
    # blank editor.
    my $spec = $dispatcher->resolve_route_segments( \@segments )
      || $dispatcher->resolve_route_segments( \@segments, include_disabled => 1 );
    return defined $segments[1] ? [ 404, 'text/plain; charset=utf-8', "Not found\n" ] : undef if !$spec;
    if ( !@{ $spec->{skill_layers} || [] } ) {
        return [ 404, 'text/plain; charset=utf-8', "Not found\n" ];
    }

    return $dispatcher->route_response(
        app          => $self,
        skill_name   => $spec->{skill_name},
        route        => join( '/', @{ $spec->{route_segments} || [] } ),
        query_params => defined $args{raw_query} && $args{raw_query} ne ''
          ? { _parse_query( _strip_editor_markers( $args{raw_query} ) ) }
          : $args{query_params} || {},
        body_params  => $args{body_params}  || {},
        remote_addr  => $args{remote_addr},
        headers      => $args{headers} || {},
        path         => '/app/' . $id,
    );
}

# _resolve_skill_route_spec(@segments)
# Resolves the longest installed skill-prefix for a slash-delimited route tail.
# Input: one list of path segments.
# Output: hash reference with skill_name, route_segments, and skill_layers, or undef.
sub _resolve_skill_route_spec {
    my ( $self, @segments ) = @_;
    return $self->_skill_dispatcher->resolve_route_segments( \@segments );
}

# _custom_skill_route_response(%args)
# Resolves one non-smart custom route path. Runtime custom routes are
# served by dispatch_request before the primary routes (issue 866);
# skill custom routes still resolve here after the primary routes have
# declined to handle the request.
# Input: normalized request metadata plus route_path.
# Output: response array reference or undef when no custom skill route matches.
sub _custom_skill_route_response {
    my ( $self, %args ) = @_;
    my $route_path = $args{route_path} || '';
    return if $route_path eq '' || $route_path eq '/';
    my $spec = $self->_skill_dispatcher->resolve_custom_route_path($route_path);
    return if !$spec;
    if ( ( $spec->{skill_name} // '' ) eq '' ) {
        my $kind = $spec->{kind} || '';
        my $dispatch_path = '';
        if ( $kind eq 'app' ) {
            $dispatch_path = '/app/' . ( $spec->{route_id} // '' );
        }
        elsif ( $kind eq 'ajax' ) {
            $dispatch_path = '/ajax/' . ( $spec->{ajax_file} // '' );
        }
        elsif ( grep { $_ eq $kind } qw(js css others) ) {
            $dispatch_path = '/' . $kind . '/' . ( $spec->{file} // '' );
        }
        return if $dispatch_path eq '';
        local $self->{_custom_route_redispatch} = 1;
        return $self->dispatch_request(
            %args,
            path => $dispatch_path,
        );
    }
    if ( ( $spec->{kind} || '' ) eq 'app' ) {
        return $self->skill_route_response(
            %args,
            path              => $route_path,
            route             => $spec->{route_id},
            skill_name        => $spec->{skill_name},
            custom_route_path => $route_path,
        );
    }
    if ( ( $spec->{kind} || '' ) eq 'ajax' ) {
        return $self->skill_ajax_file_response(
            %args,
            ajax_file    => $spec->{ajax_file},
            default_type => $spec->{type} || '',
            skill_name   => $spec->{skill_name},
        );
    }
    if ( grep { $_ eq ( $spec->{kind} || '' ) } qw(js css others) ) {
        return $self->skill_static_file_response(
            %args,
            default_type => $spec->{type} || '',
            file         => $spec->{file},
            skill_name   => $spec->{skill_name},
            type         => $spec->{kind},
        );
    }
    return;
}

# _skill_dispatcher()
# Builds the skill dispatcher used by web route helpers that resolve layered
# skill routes, ajax handlers, and static assets.
# Input: none.
# Output: Developer::Dashboard::SkillDispatcher object.
sub _skill_dispatcher {
    my ($self) = @_;
    require Developer::Dashboard::SkillDispatcher;
    return $self->{_skill_dispatcher}
      if blessed( $self->{_skill_dispatcher} )
      && $self->{_skill_dispatcher}->isa('Developer::Dashboard::SkillDispatcher');
    $self->{_skill_dispatcher} = Developer::Dashboard::SkillDispatcher->new(
        paths => $self->{pages} ? $self->{pages}{paths} : undef,
    );
    return $self->{_skill_dispatcher};
}

# _skill_route_spec($kind, $skill_name, $target)
# Resolves one custom skill route specification for default mime handling.
# Input: route kind string, skill name string, and relative route target.
# Output: route spec hash reference or undef.
sub _skill_route_spec {
    my ( $self, $kind, $skill_name, $target ) = @_;
    return if !defined $kind || !length $kind || !defined $skill_name || !length $skill_name || !defined $target || !length $target;
    return $self->_skill_dispatcher->skill_route_spec( $kind, $skill_name, $target );
}

# _skill_ajax_route_spec($skill_name, $ajax_file)
# Resolves one custom skill ajax route specification for default mime handling.
# Input: skill name string and relative ajax file name.
# Output: route spec hash reference or undef.
sub _skill_ajax_route_spec {
    my ( $self, $skill_name, $ajax_file ) = @_;
    return $self->_skill_route_spec( 'ajax', $skill_name, $ajax_file );
}

# _missing_named_page_response($id)
# Builds the editor response for an unknown /app/<id> route using a blank bookmark template.
# Input: requested app id string without the /app/ prefix.
# Output: response array reference containing the edit view.
sub _missing_named_page_response {
    my ( $self, $id ) = @_;
    return $self->_not_found_shell_or_standing( '/app/' . $id ) if $self->_editor_disabled;
    my $bookmark_path = $self->_saved_page_url($id);
    my $instruction = join "\n",
        'TITLE: Developer Dashboard',
        ':--------------------------------------------------------------------------------:',
        "BOOKMARK: $bookmark_path",
        ':--------------------------------------------------------------------------------:',
        'HTML:',
        '',
        'Blank page',
        '';
    my $page = Developer::Dashboard::PageDocument->from_instruction($instruction);
    $page->{meta}{raw_instruction} = $instruction;
    $page->{meta}{source_kind} = 'saved';
    # Issue 698: this seat also serves ids the editable loaders
    # could not open, which is not the same as nothing standing
    # there. A raw, corrupt, empty, nested or non-ASCII saved
    # entry, and a skill page through its bookmarks/ alias,
    # stand at the address in the product's own standing check,
    # so they never carry missing, no-page-saved or
    # save-to-create words - an invite to save the blank template
    # over them. Only where nothing stands must the editor say
    # so rather than let the template read as a page that already
    # holds blocks. The address named is the canonical browser
    # href alone - percent-encoded once, segment by segment, no
    # query, token or filesystem path - never the raw request
    # path, so a script-shaped or query-carrying id shows nothing
    # it should not. An id that normalises to no address names
    # none.
    if ( !$self->_named_page_exists($id) ) {
        my $missing_address = $self->_saved_page_href($id);
        $page->{meta}{missing_address} = $missing_address if $missing_address ne '';
    }
    return [ 200, 'text/html; charset=utf-8', $self->_edit_html($page) ];
}

# _build_query($params)
# Builds a URL query string from a flat hash reference.
# Input: flat hash reference of request parameters.
# Output: URL-encoded query string.
sub _build_query {
    my ($params) = @_;
    return '' if ref($params) ne 'HASH' || !%{$params};
    # An array value stands as repeated pairs, never a
    # stringified reference: duplicate mode keys travel whole
    # through an internal bookmark forward for the destination
    # to judge (issue 658).
    return join '&', map {
        my $key = $_;
        map {
            URI::Escape::uri_escape( _utf8_bytes($key) ) . '='
              . URI::Escape::uri_escape( _utf8_bytes( defined $_ ? $_ : '' ) )
          } ref( $params->{$key} ) eq 'ARRAY' ? @{ $params->{$key} } : ( $params->{$key} );
    } sort keys %{$params};
}

# _ajax_error_bytes($text)
# Issue 656: handler errors may reach the caller, absolute paths
# never do. A death, a compile error, a shell or Python failure
# and a raw module $@ all name the file by its absolute home or
# install path, so every absolute spelling is replaced whole
# before the text leaves: a Windows drive or UNC name, a rooted
# backslash name, and a rooted forward-slash name. The slash rule
# asks that no word character stand before the root, so ordinary
# error words carrying a slash inside them survive, and it stops
# at whitespace and quotes, so the message around the path, the
# line number included, is kept. A path holding a space loses its
# rooted head, so the absolute name itself never stands in the
# body. Handler stdout is never put through here: that is the
# handler's own answer, not an error body.
# Input: error text or bytes, possibly undef.
# Output: bytes with every absolute path replaced by [path].
sub _ajax_error_bytes {
    my ($text) = @_;
    $text = _utf8_bytes( defined $text ? "$text" : '' );
    $text =~ s{[A-Za-z]:[\\/][^\s'":;()\[\]<>]*}{[path]}g;
    $text =~ s{\\\\[^\s'":;()\[\]<>]+}{[path]}g;
    $text =~ s{(?<![A-Za-z0-9_.\-])\\(?:[^\s\\'":;()\[\]<>]+\\)+[^\s'":;()\[\]<>]*}{[path]}g;
    $text =~ s{(?<![A-Za-z0-9_.\-])/[^\s'":;()\[\]<>]+}{[path]}g;
    return $text;
}

# _ajax_deadline_ms($name, $default)
# Issue 656, Ryan ruling 19 Dec 2026: one env-tunable ajax
# deadline. Non-numeric, zero or negative falls to the shipped
# default; zero is never no-limit and there is no off switch -
# an operator who needs longer sets a larger number.
# Input: env name, shipped default in milliseconds.
# Output: positive milliseconds.
sub _ajax_deadline_ms {
    my ( $name, $default ) = @_;
    my $value = $ENV{$name};
    return $default if !defined $value || $value !~ /\A\s*\+?([0-9]+(?:\.[0-9]*)?)\s*\z/;
    my $ms = $1 + 0;
    return $ms > 0 ? $ms : $default;
}

# _run_ajax_stream(%args)
# Runs one ajax handler, saved file or token code, against a
# response whose status is not decided until it has to be.
# Issue 656: the headers wait until the verdict is known on the
# ordinary road, and for the first stdout byte or the exit on
# the singleton streaming road; a handler that
# dies, fails to compile, exits non-zero, is killed by a signal
# or cannot launch before printing anything answers 500, never
# the 200 that used to be sent before it even ran. Stderr is
# held, capped, and appended sanitised at the end, because a
# path split across two live chunks could not be recognised in
# either, and because stderr alone must not commit a 200 over a
# death. An ordinary handler is buffered whole (Ryan, 19 Dec
# 2026), so output before a death answers 500 with the partial
# output dropped; a singleton handler streams live and keeps
# the 200 its first byte committed. A caller that supplies
# no begin callback (a direct internal drain) gets the same
# bytes with no status to decide.
# Input: writer and optional begin callbacks, saved_path or code
#        and page, params, type, and optional skill layer roots.
# Output: none; the response is written through the callbacks.
sub _run_ajax_stream {
    my ( $self, %args ) = @_;
    # Q defect, PR674: a direct drain with no writer, or a
    # non-CODE one, is a clean no-op drain - the verdict still
    # commits through begin, the bytes are discarded, never a
    # raw death carrying this module's path.
    my $writer = ref( $args{writer} ) eq 'CODE' ? $args{writer} : sub {1};
    my $begin  = ref( $args{begin} ) eq 'CODE' ? $args{begin} : sub {1};
    my $committed = 0;
    my $commit    = sub {
        my ($status) = @_;
        return 1 if $committed;
        $committed = 1;
        return $begin->($status);
    };
    my $stderr     = '';
    my $stderr_cut = 0;
    my $stderr_writer = sub {
        my ($chunk) = @_;
        return 1 if !defined $chunk || $chunk eq '';
        $chunk = _utf8_bytes($chunk);
        my $room = 262_144 - length $stderr;
        if ( $room <= 0 ) {
            $stderr_cut = 1;
        }
        elsif ( length $chunk > $room ) {
            $stderr .= substr( $chunk, 0, $room );
            $stderr_cut = 1;
        }
        else {
            $stderr .= $chunk;
        }
        return 1;
    };
    # Ryan, 19 Dec 2026: an ordinary handler is buffered whole,
    # so output printed before a death still answers a failure
    # status. The singleton parameter is the genuine streaming
    # opt-in a page emits for a long handler, so that road alone
    # keeps live streaming and commits at its first byte.
    my $streaming = ( $args{saved_path} || '' ) ne ''
      && defined $args{params}{singleton}
      && $args{params}{singleton} ne '';
    my @buffered;

    # Issue 656, Ryan ruling 19 Dec 2026: silence is the hang
    # signal and output is liveness. Ordinary gets an idle limit
    # (no stdout AND no stderr chunk, either resets it) and a
    # total ceiling whatever it prints, which also bounds the
    # slow drip under the byte ceiling and the gone client the
    # buffered writer cannot see. A singleton, the genuine
    # long-streaming opt-in, gets idle only and no total. Token
    # code takes the ordinary limits. No 30 second total: no
    # such abort stands on this road and a long dashboard action
    # has no per-handler field to say it is long.
    my $idle_ms = $streaming
      ? _ajax_deadline_ms( 'DEVELOPER_DASHBOARD_AJAX_SINGLETON_IDLE_TIMEOUT_MS', 300_000 )
      : _ajax_deadline_ms( 'DEVELOPER_DASHBOARD_AJAX_IDLE_TIMEOUT_MS', 300_000 );
    my $total_ms = $streaming
      ? undef
      : _ajax_deadline_ms( 'DEVELOPER_DASHBOARD_AJAX_TIMEOUT_MS', 1_800_000 );
    my $timed_out_finish = sub {

        # Silence after a committed 200 (a singleton) ends the
        # stream; the status is neither taken back nor faked,
        # and no failure body is appended to live output.
        return if $committed;
        $commit->(504);
        $writer->("Ajax handler timed out\n");
        return;
    };

    # Issue 656, Hugo medium: buffering whole needs a hard
    # ceiling, or a large or input-amplifiable ordinary handler
    # grows server memory without bound per concurrent request.
    # Past 8 MiB the writer answers false, which stops a saved
    # child at the ceiling on both legs (the streamer's
    # disconnect road terminates it), and the answer is a small
    # failure, never the held output. In-process token code
    # cannot be stopped that way, so its later chunks are
    # dropped and the same failure answers; memory is bounded
    # either way. A singleton streams live and holds nothing,
    # so no ceiling applies there.
    my $stdout_bytes = 0;
    my $over_ceiling = 0;
    my $stdout_writer = sub {
        my ($chunk) = @_;
        return 1 if !defined $chunk || $chunk eq '';
        if ( !$streaming ) {
            return 0 if $over_ceiling;
            $stdout_bytes += length _utf8_bytes($chunk);
            if ( $stdout_bytes > 8_388_608 ) {
                $over_ceiling = 1;
                @buffered     = ();
                return 0;
            }
            push @buffered, $chunk;
            return 1;
        }
        $commit->(200);
        my $continued = $writer->($chunk);
        return defined $continued ? $continued : 1;
    };
    my $finish = sub {
        my ( $failed, $error ) = @_;
        my $held = _ajax_error_bytes($stderr);
        $held .= "[stderr truncated]\n" if $stderr_cut;
        $error = _ajax_error_bytes($error);
        if ( $over_ceiling && !$committed ) {
            $commit->(500);
            $writer->("Ajax handler output exceeded the 8 MiB ceiling\n");
            return;
        }
        if ( $failed && !$committed ) {
            # Buffered partial output is dropped, never the body
            # of a failure.
            $commit->(500);
            my $body = $held . $error;
            $body = "Ajax handler failed\n" if $body =~ /\A\s*\z/;
            $writer->($body);
            return;
        }
        $commit->(200);
        $writer->($_) for @buffered;
        $writer->($held)  if $held ne '';
        $writer->($error) if $error ne '';
        return;
    };

    if ( ( $args{saved_path} || '' ) ne '' ) {
        my $result = eval {
            $self->{runtime}->stream_saved_ajax_file(
                path          => $args{saved_path},
                page          => $args{params}{page} // '',
                type          => $args{type},
                params        => $args{params},
                skill_layers  => $args{skill_layers},
                stdout_writer => $stdout_writer,
                stderr_writer => $stderr_writer,
                idle_timeout_ms  => $idle_ms,
                total_timeout_ms => $total_ms,
            );
        };
        my $error = $@;
        return $finish->( 1, $error || "Ajax handler failed\n" ) if !$result;

        # The ceiling stops the child through the same road, but
        # that client stands and is owed the failure.
        return $finish->( 1, '' ) if $over_ceiling;
        return $timed_out_finish->() if $result->{timed_out};

        # The client went away mid-stream and the worker was
        # stopped for it: nobody stands to read a failure body,
        # and the status that client saw was already committed.
        return if $result->{disconnected};
        return $finish->( ( $result->{status} || 0 ) != 0 ? 1 : 0, '' );
    }

    my @returned;
    my $returned_bytes = 0;
    my $result         = eval {
        $self->{runtime}->stream_code_block(
            code            => $args{code},
            page            => $args{page},
            source          => 'transient',
            state           => {},
            runtime_context => { params => $args{params} },
            stdout_writer   => $stdout_writer,
            stderr_writer   => $stderr_writer,

            # The deadline arrives as an argument, never a
            # global: stream_code_block also runs page CODE,
            # which this ticket does not time.
            idle_timeout_ms  => $idle_ms,
            total_timeout_ms => $total_ms,
            return_writer    => sub {

                # Returned values are output under the same
                # ceiling, judged as they arrive so the holding
                # list itself never grows without bound.
                return 0 if $over_ceiling;
                $returned_bytes += length _utf8_bytes( $_[0] );
                if ( $stdout_bytes + $returned_bytes > 8_388_608 ) {
                    $over_ceiling = 1;
                    @buffered     = ();
                    @returned     = ();
                    return 0;
                }
                push @returned, $_[0];
                return 1;
            },
        );
    };
    my $error = $@;
    return $finish->( 1, $error || "Ajax handler failed\n" ) if !$result;
    return $timed_out_finish->() if $result->{timed_out};
    $error = $result->{error} || '';
    # Returned values are output, so they are judged with the
    # verdict known: flushed on a clean run, and after output
    # already committed, never as the body of a failure.
    if ( $error eq '' || $committed ) {
        $stdout_writer->($_) for @returned;
    }
    return $finish->( $error ne '' ? 1 : 0, $error );
}

# _legacy_ajax_response(%args)
# Decodes and executes an older /ajax token payload.
# Input: request params and metadata, including optional skill layer roots.
# Output: response array reference.
sub _legacy_ajax_response {
    my ( $self, %args ) = @_;
    # Issue 658: Ajax is designed execution outside any mode
    # judgement, so the duplicate mode array the parser keeps
    # for that judgement never reaches a handler. Collapsed
    # here, the one seat every Ajax route converges on, saved,
    # skill, /ajax/<file>, custom and the transient token code
    # block alike, the handler reads the last value a string in
    # QUERY_STRING exactly once, the params JSON and params(),
    # as it did before this issue. Nothing is judged: an unknown
    # or recognised mode, differing or identical, executes.
    my $params = _handler_params( $args{params} );
    my $type  = $params->{type} || 'text';
    my $code;
    my $saved_path = '';
    if ( ( $args{saved_ajax_path} // '' ) ne '' ) {
        $saved_path = $args{saved_ajax_path};
        return [ 404, 'text/plain; charset=utf-8', "Ajax handler not found\n" ] if !-f $saved_path;
    }
    elsif ( ( $params->{file} // '' ) ne '' ) {
        my $runtime_root = $self->{pages}{paths} ? $self->{pages}{paths}->runtime_root : '';
        $saved_path = eval {
            Developer::Dashboard::Zipper::saved_ajax_file_path(
                file         => $params->{file},
                runtime_root => $runtime_root,
            );
        };
        return [ 400, 'text/plain; charset=utf-8', _ajax_error_bytes($@) ] if $@;
        return [ 404, 'text/plain; charset=utf-8', "Ajax handler not found\n" ] if $saved_path eq '' || !-f $saved_path;
        # Issue 656, Ryan 19 Dec 2026: resolved containment as
        # pages and static have it. A symlink inside the ajax
        # tree pointing outside it never executes; identity
        # resolution, not abs_path, so Windows links count too.
        return [ 404, 'text/plain; charset=utf-8', "Ajax handler not found\n" ]
          if !_same_or_descendant_path(
            $saved_path,
            File::Spec->catdir( $runtime_root, 'dashboards', 'ajax' ),
            empty_fallback => 0,
          );
    }
    elsif ( defined $params->{token} && length $params->{token}
        && ( $params->{file} // '' ) eq '' ) { my $token = $params->{token};
        $code = eval { decode_payload($token) };
        # Issue 656: never the raw $@, which names the module by
        # its absolute install path.
        return [ 400, 'text/plain; charset=utf-8', _ajax_error_bytes($@) ] if $@;
    }
    else {
        return [ 400, 'text/plain; charset=utf-8', "missing token\n" ];
    }
    my $page = Developer::Dashboard::PageDocument->new(
        id    => ( defined $params->{page} && length $params->{page} ? $params->{page} : ( $params->{file} // '' ) ),
        title => 'Bookmark Ajax',
    );
    # Issue 656: 200 here is the status a clean run commits, not
    # one sent up front. deferred_status tells the Dancer seam to
    # hold the headers until _run_ajax_stream decides, at the
    # first stdout byte or the exit; a direct internal drain,
    # which supplies no begin callback, reads the same bytes.
    return [
        200,
        _ajax_content_type($type),
        {
            deferred_status => 1,
            stream          => sub {
                my ( $writer, $begin ) = @_;
                $self->_run_ajax_stream(
                    writer       => $writer,
                    begin        => $begin,
                    saved_path   => $saved_path,
                    code         => $code,
                    page         => $page,
                    params       => $params,
                    type         => $type,
                    skill_layers => $args{skill_layers},
                );
            },
        },
    ];
}

# _ajax_content_type($type)
# Maps symbolic Ajax response types to concrete content types while accepting
# raw mime strings from skill route metadata.
# Input: symbolic type string or raw mime type string.
# Output: HTTP content type string.
sub _ajax_content_type {
    my ($type) = @_;
    my %types = (
        html => 'text/html; charset=utf-8',
        text => 'text/plain; charset=utf-8',
        json => 'application/json; charset=utf-8',
        js   => 'application/javascript; charset=utf-8',
        xml  => 'application/xml; charset=utf-8',
        yml  => 'text/plain; charset=utf-8',
        yaml => 'text/plain; charset=utf-8',
        xslt => 'application/xml; charset=utf-8',
    );
    my $value = defined $type && $type ne '' ? $type : 'text';
    return $types{$value} if exists $types{$value};
    return $value if $value =~ m{/};
    return 'text/plain; charset=utf-8';
}

# _legacy_ajax_allowed($params)
# Checks whether an older /ajax request is allowed under the transient token policy.
# A file value must not soften this: _legacy_ajax_response gives the token strict
# precedence over file and saved_ajax_path, so a request carrying a token reaches
# tokenized code execution no matter what file value travels beside it.
# Input: flat request parameter hash reference.
# Output: boolean true when no caller token is present, a saved file is selected,
# or transient token URLs are enabled for the bare token route.
sub _legacy_ajax_allowed {
    my ( $self, $params ) = @_;
    return 1 if ref($params) ne 'HASH';
    return 1 if ( $params->{file} // '' ) ne '';
    return 1 if ( $params->{token} // '' ) eq '';
    return _transient_url_tokens_allowed();
}

# ajax_singleton_stop_response(%args)
# Terminates one saved-Ajax singleton worker on explicit browser page-lifecycle cleanup.
# Input: normalized request params containing one singleton name.
# Output: response array reference - no-content only when
# the stop verdict is clean, an error status while a
# survivor stands (issue 479: never a clean 204 over a
# worker that did not stop).
# Trust note (DD-626, Q-028): any caller who passes the normal auth gate -
# helper, admin, or API tier alike - may stop ANY singleton by name, including
# one a different user started. Singleton names are page-defined identifiers,
# not per-user secrets, so this is a deliberate design choice rather than an
# oversight: within this tool's local-first, small-trusted-circle trust model,
# cross-user interference between authenticated helpers is accepted and no
# per-user ownership tracking is added.
sub ajax_singleton_stop_response {
    my ( $self, %args ) = @_;
    return $self->_no_editor_shell_or_standing if $self->_editor_disabled;
    my ($params) = $self->_request_params(%args);
    my $singleton = $self->{runtime}->_normalize_saved_ajax_singleton( $params->{singleton} );
    return [ 500, 'text/plain; charset=utf-8', "Singleton worker did not stop\n" ]
      if $singleton ne ''
      && !$self->{runtime}->_kill_saved_ajax_singleton($singleton);
    return [ 204, 'text/plain; charset=utf-8', '' ];
}

# _handler_params($params)
# Issue 658: the handler-facing copy of one merged parameter
# hash. Duplicate mode keys stand whole at the one parser only
# so a mode judgement can refuse a contradiction; a consumer
# outside that judgement must never inherit the array where a
# last-wins string stood before this issue. The merge has
# already let the body win whole over the query, so collapsing
# a surviving array to its last element is exactly the old
# last-wins reading, QUERY_STRING carrying the pair once.
# Audit of every parser consumer (19 Dec 2026): Ajax collapses
# at _legacy_ajax_response and the actions at _action_response
# (the saved page action and the transient POST /action) and
# _encoded_action_response (the encoded atoken action), though
# no action runner reads the request params today, so no future
# runner inherits the array. A prepared page already collapses
# in PageRuntime, page state deletes mode outright, a skill
# raw-URL merge already takes an array's last element, query
# building expands an array to repeated pairs for the internal
# bookmark forward whose destination must judge them whole and
# for an external redirect, and the remaining readers (login,
# singleton stop, the dd_play and dd_render markers, the named
# editor and source) never hand mode to a handler at all. The
# judged faces, instruction, token, editor POST and skill page,
# keep the array whole until page_request_mode has read it.
# Input: parameter hash reference, possibly missing.
# Output: a copy with an array mode collapsed to its last value.
sub _handler_params {
    my ($params) = @_;
    return {} if ref($params) ne 'HASH';
    my %params = %{$params};
    $params{mode} = @{ $params{mode} } ? $params{mode}[-1] : ''
      if ref( $params{mode} ) eq 'ARRAY';
    return \%params;
}

# _parse_query($query)
# Parses a URL-encoded query/body string into a flat parameter hash.
# Input: query string.
# Output: key/value hash.
sub _parse_query {
    my ($query) = @_;
    return () if !defined $query || $query eq '';
    # Markers separated at the one parser, query and body alike:
    # parsed raw, a semicolon marker is already swallowed into a
    # value or swallowing its pair, and no hash delete downstream
    # can put either right in a redirect or the runtime state.
    $query = separate_editor_markers($query);
    my %params;
    for my $pair ( split /&/, $query ) {
        my ( $k, $v ) = split /=/, $pair, 2;
        next if !defined $k || $k eq '';
        $k =~ tr/+/ /;
        my $name = uri_unescape($k);
        if ( defined $v && $name ne 'token' && $name ne 'atoken' ) {
            $v =~ tr/+/ /;
        }
        # A form carries UTF-8 bytes; the request boundary is
        # where they become text, once, so an instruction, its
        # STASH and its title are stored and answered encoded
        # exactly once. Invalid bytes stand untouched.
        my $key   = _utf8_text($name);
        my $value = defined $v ? _utf8_text( uri_unescape($v) ) : '';
        # Issue 658: duplicate mode keys stand whole, an array
        # in the order they arrived, so differing duplicates
        # can be judged the contradiction they are instead of
        # the last one silently winning; identical duplicates
        # are the one mode they name. Every other duplicate key
        # stands last-wins as it always has.
        if ( $key eq 'mode' && exists $params{mode} ) {
            $params{mode} = [ $params{mode} ] if ref( $params{mode} ) ne 'ARRAY';
            push @{ $params{mode} }, $value;
        }
        else {
            $params{$key} = $value;
        }
    }
    return %params;
}

# _request_params(%args)
# Parses the normalized raw query/body strings for one request.
# Input: request method, raw query string, and raw body string.
# Output: query-parameter and body-parameter hash references.
sub _request_params {
    my ( $self, %args ) = @_;
    my $query = defined $args{query} ? $args{query} : '';
    my $body  = defined $args{body}  ? $args{body}  : '';
    my $method = uc( $args{method} || 'GET' );
    my %params = _parse_query($query);
    my %body_params = $method eq 'POST' ? _parse_query($body) : ();
    return ( \%params, \%body_params );
}

# _page_with_runtime_state($page, %args)
# Merges request-time state into a page document before rendering or actions.
# Input: page document object plus query/body/context metadata.
# Output: updated page document object.
sub _page_with_runtime_state {
    my ( $self, $page, %args ) = @_;
    my %params = (
        %{ $args{query_params} || {} },
        %{ $args{body_params}  || {} },
    );
    my $request_ctx = $self->{_current_request_context} || {};
    delete @params{ grep { exists $params{$_} } qw(token atoken id mode instruction dd_play dd_render dd_autosave dd_autosave_token dd_ack_nonces dd_ordering) };
    $page->merge_state(\%params) if %params;
    $page->{meta}{request_context} = {
        host        => $args{headers}{host} || $request_ctx->{host} || '',
        path        => $args{path} || '',
        remote_addr => $args{remote_addr} || $request_ctx->{remote_addr} || '',
        tier        => $request_ctx->{tier} || 'helper',
        username    => $request_ctx->{username} || '',
        role        => $request_ctx->{role} || '',
    };
    return $page;
}

# _login_redirect_target(%args)
# Builds the original request path/query that helper login should return to.
# Input: normalized request path and query values.
# Output: sanitized relative redirect target string, defaulting to '/'.
sub _login_redirect_target {
    my ( $self, %args ) = @_;
    my $path = defined $args{path} && $args{path} ne '' ? $args{path} : '/';
    my $query = defined $args{query} && $args{query} ne '' ? '?' . $args{query} : '';
    # Issue 655: the request path arrives percent-decoded once,
    # so its bytes are data, not URL syntax: a hash in an id is
    # no fragment, a question mark no query, a literal percent
    # no escape. Encode each segment on the way out, separators
    # literal, query untouched byte for byte. The sanitiser
    # then judges the encoded target, never re-encodes it.
    $path = join '/', map { uri_escape($_) } split m{/}, _utf8_bytes($path), -1;
    return $self->_sanitize_redirect_target( $path . $query );
}

# _sanitize_redirect_target($target)
# Validates a post-login redirect target so helpers only return to local app routes.
# A target is only safe when the browser's own URL parser cannot re-read it as an
# authority. Two byte classes do exactly that after the value leaves this server:
# a backslash, which URL parsers fold to a forward slash, and a raw tab, newline
# or carriage return, which URL parsers strip before parsing - so "/\evil.com"
# and "/<tab>/evil.com" both arrive as the protocol-relative "//evil.com". Any
# legitimate local target percent-encodes those bytes, so rejecting the whole
# ASCII control range costs nothing and closes the class rather than one byte.
# Input: requested redirect target string.
# Output: safe relative redirect target string, or '/' when invalid.
sub _sanitize_redirect_target {
    my ( $self, $target ) = @_;
    $target = _trim( _utf8_bytes($target) );
    return '/' if $target eq '';
    return '/' if $target !~ m{\A/};
    return '/' if $target =~ m{\A//};
    return '/' if $target =~ m{\\};
    return '/' if $target =~ m{[\x00-\x1f\x7f]};

    # Issue 655: a raw hash or question mark here is URL syntax
    # (the login target has already encoded the ones that are
    # data), so path, query and fragment are judged apart. The
    # path is also judged decoded once, by outcome: an encoded
    # slash or backslash at the authority seat, an encoded
    # control anywhere, or an encoded spelling of /login is
    # the same target the raw checks above refuse, one decode
    # later. Encoded data deeper in the path - a%23b, a%2500b,
    # a nested %2F - stands exactly as spelled.
    my ( $before_fragment, $fragment ) = split /#/, $target, 2;
    my ( $path, $query ) = split /\?/, $before_fragment, 2;
    my $decoded = uri_unescape($path);
    return '/' if $decoded =~ m{\A/[/\\]};
    return '/' if $decoded =~ m{[\x00-\x1f\x7f]};
    return '/' if $decoded =~ m{\A/login(?:\z|[/?#])};

    # What leaves is valid header ASCII: standing percent
    # escapes and path characters keep their spelling, every
    # other path byte is encoded, and the query and fragment
    # stay exact apart from bytes no header may carry.
    $path =~ s{(%[0-9A-Fa-f]{2})|([^A-Za-z0-9\-._~!\$&'()*+,;=:\@/])}
              { defined $1 ? $1 : sprintf '%%%02X', ord $2 }ge;
    my $safe = $path;
    for my $part ( [ '?', $query ], [ '#', $fragment ] ) {
        next if !defined $part->[1];
        my $text = $part->[1];
        $text =~ s/([^\x21-\x7e])/sprintf '%%%02X', ord $1/ge;
        $safe .= $part->[0] . $text;
    }
    return $safe;
}

# _normalized_saved_page_id($id)
# Normalizes one saved bookmark id for route generation. Canonical flat ASCII
# ids return directly; other input keeps the established whitespace and prefix
# normalization path.
# Input: saved bookmark id string, optionally already prefixed with /app/.
# Output: bookmark id string without leading /app/ or duplicate slashes.
sub _normalized_saved_page_id {
    my ( $self, $id ) = @_;
    return "$id"
      if defined $id && !ref($id) && $id =~ /\A[A-Za-z0-9_.-]+\z/;
    $id = _trim($id);
    $id =~ s{\A/+app/+}{};
    $id =~ s{\A/+}{};
    return $id;
}

# _saved_page_url($id)
# Builds the canonical /app/<id> route for one saved bookmark id.
# Input: saved bookmark id string.
# Output: canonical /app/<id> path string, or empty string when id is empty.
sub _saved_page_url {
    my ( $self, $id ) = @_;
    my $normalized = $self->_normalized_saved_page_id($id);
    return '' if $normalized eq '';
    return '/app/' . $normalized;
}

# _saved_page_href($id)
# Builds the browser-facing /app/<id> hyperlink for one saved bookmark id.
# Unlike _saved_page_url, which stays in decoded PATH_INFO space for
# request-context paths and the BOOKMARK: document field, this form is for
# HTML emission: each path segment is percent-encoded so ids carrying #, ?,
# %, or spaces survive as valid URLs, while the / separators stay raw so the
# route table still sees the nested segments.
# Input: saved bookmark id string.
# Output: percent-encoded /app/<id> href string, or empty string when id is empty.
sub _saved_page_href {
    my ( $self, $id ) = @_;
    my $normalized = $self->_normalized_saved_page_id($id);
    return '' if $normalized eq '';
    return '/app/' . join '/', map { uri_escape( _utf8_bytes($_) ) } split m{/+}, $normalized;
}

# _saved_render_redirect_response($id)
# Issue 651: the one direct Play landing, shared by the page_edit
# rename and the blank editor at the root. The destination is the
# ack's own - the stored id normalised by the server and
# percent-encoded segment by segment under /app/, so no typed id
# can name another origin - with the render marker the blur road
# navigates with, so a nested id ending in an editor shape still
# renders. 303, so the landing is a GET whatever posted.
# Input: stored saved page id.
# Output: 303 response array reference, or undef when the id
# names no destination.
sub _saved_render_redirect_response {
    my ( $self, $id ) = @_;
    my $destination = $self->_saved_page_href($id);
    return if $destination eq '';
    return [ 303, 'text/plain; charset=utf-8', "Redirecting\n",
        { Location => $destination . '?dd_render=1' } ];
}

# _top_chrome_html($page, $urls, $options)
# Builds shared top-of-page chrome. Saved render views link Share to render,
# View Source to plain text, and Edit to the editor; editor and transient
# chrome retain their established doors.
# Input: page document object, hash reference of edit/render/source
# URLs, and an optional options hash reference. Under
# identity_in_caller the caller already shows the user and
# Logout (the root editor topbar, issue 686), so the strip
# emits neither, and emits nothing at all rather than an
# empty bordered row when no share, nav or status stands.
# Rendered pages pass no options and keep identity here.
# Output: HTML snippet string.
sub _top_chrome_html {
    my ( $self, $page, $urls, $options ) = @_;
    $urls    ||= {};
    $options ||= {};
    my $identity_in_caller = $options->{identity_in_caller} ? 1 : 0;
    my $readonly = $self->_editor_disabled;
    my $mode  = $page->mode || 'edit';
    my $source_kind = $page->{meta}{source_kind} || '';
    my $saved_render = $mode eq 'render'
      && ( $source_kind eq 'saved' || $source_kind eq 'skill' )
      && !$page->{meta}{in_memory_skill_render};
    my $share = $readonly ? '' : ( $saved_render ? ( $urls->{render} || '' ) : ( $urls->{edit} || '' ) );
    # A rendered page id ending in /source or /edit collides with
    # the source and editor routes. Keep the render marker on its
    # Share href so following the link dispatches the page itself.
    my $page_id = $page->id // '';
    $share .= '?dd_render=1'
      if $saved_render && $share =~ m{\A/app/}
      && $page_id =~ m{.+/(?:source|edit)\z};
    my $play  = $readonly ? '' : ( $urls->{render} || '' );
    my $src   = $readonly ? '' : ( $urls->{source} || '' );
    my $ctx   = $page->{meta}{request_context} || {};
    my @links;
    push @links, qq{<button type="button" class="chrome-button" id="play-button" data-play-url="} . _escape_html_attr($play) . qq{" title="Open the rendered page" aria-label="Open the rendered page">Play</button>} if $mode ne 'render' && $play ne '';
    push @links, qq{<a href="} . _escape_html_attr($src) . qq{" id="view-source-url">View Source</a>} if $mode ne 'edit' && $src ne '';
    push @links, qq{<a href="} . _escape_html_attr( $urls->{edit} || '' ) . qq{" id="edit-url">Edit this page</a>}
      if $saved_render && !$readonly && ( $urls->{edit} || '' ) ne '';
    push @links, q{<a href="/logout" id="logout-url">Logout</a>}
      if !$identity_in_caller && ( $ctx->{tier} || '' ) eq 'helper';
    my $nav = join ' ', @links;
    my $hide_indicators = $self->_indicators_disabled;
    my $status = $hide_indicators ? q{} : $self->_prompt_summary;
    my $context = $hide_indicators ? q{} : $self->_top_context_html( $page, $options );
    my $share_html = $share ne ''
      ? qq{<div><a href="} . _escape_html_attr($share) . qq{" id="share-url">Right Click Copy &amp; Share or Bookmark This Page</a></div>}
      : q{};
    my $nav_html = $nav ne '' ? qq{<div style="margin-top:6px">$nav</div>} : q{};
    # The colour-emoji families must trail the text families: they carry the
    # keycap bases U+0030-U+0039 and U+002E, so leading with them paints plain
    # ASCII host addresses and timestamps at emoji advance widths, producing an
    # unbreakable token that overflowed 320px viewports. Trailing them still
    # supplies the indicator icons, which no serif text font covers.
    # min-width:0 plus overflow-wrap:anywhere keep this flex column shrinkable
    # below its min-content width whatever the host name or status text says.
    my $right_html = $hide_indicators
      ? q{}
      : sprintf(
        q{<div style="text-align:right;white-space:pre-wrap;overflow-wrap:anywhere;min-width:0;font-family:Georgia,'Times New Roman',serif,'Segoe UI Emoji','Noto Color Emoji','Segoe UI Symbol'">%s<span id="status-on-top">%s</span></div>},
        $context,
        $status,
      );
    my $ws_port = $self->_web_settings->{websocket_port} || 7531;
    my $script_html = $hide_indicators ? q{} : <<'HTML';
<div id="bridge-disconnected" data-dd-print-owned="live-update-notice" role="status" hidden style="margin:0 0 12px;padding:8px 12px;border:1px solid #b3261e;color:#b3261e">Live updates disconnected - reconnecting. The page may be showing stale data.</div>
<script src="/js/websocket.js"></script>
<script>
(function() {
  var topRows = [];
  function escapeTopText(value) {
    return String(value == null ? '' : value)
      .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
  }
  function escapeTopStatus(value) {
    // Collector data is text, never markup (issue 544). The
    // one restoration is the product's own icon shape: an
    // anchored numeric character reference, decimal or
    // lowercase-x hex, semicolon required. A character
    // reference parses as a character, so even a hostile
    // one cannot become an element or a handler.
    return escapeTopText(value)
      .replace(/&amp;(#(?:[0-9]+|x[0-9a-fA-F]+);)/g, '&$1');
  }
  function escapeTopAlias(value) {
    // An alias that is nothing but numeric references, every
    // one naming a real character, renders as those
    // characters - the product's whale alias. Anything else
    // is text, escaped whole.
    var text = String(value == null ? '' : value);
    if (/^(?:&#(?:[0-9]+|x[0-9a-fA-F]+);)+$/.test(text)) {
      var refs = text.match(/&#(?:x([0-9a-fA-F]+)|([0-9]+));/g) || [];
      var real = refs.every(function(ref) {
        var m = ref.match(/&#(?:x([0-9a-fA-F]+)|([0-9]+));/);
        var cp = m[1] ? parseInt(m[1], 16) : parseInt(m[2], 10);
        return cp >= 1 && cp <= 0x10FFFF && !(cp >= 0xD800 && cp <= 0xDFFF);
      });
      if (real) return text;
    }
    return escapeTopText(text);
  }
  function escapeTopAttr(value) {
    // Double-quoted attribute text (issue 741): the text
    // escapes plus the quote that would close it. No numeric
    // reference is ever restored into an attribute.
    return escapeTopText(value).replace(/"/g, '&quot;');
  }
  function renderTopStatus(items) {
    return (items || []).map(function(row) {
      // The id carries the name percent-encoded outside a
      // plain name's own characters: no quote, space or
      // equals from data can stand inside the tag at all.
      var prog = String(row.prog == null ? '' : row.prog)
        .replace(/[^A-Za-z0-9_.-]/g, function(c) {
          var h = c.charCodeAt(0).toString(16).toUpperCase();
          return '%' + (h.length < 2 ? '0' + h : h);
        });
      var name = String(row.prog == null ? '' : row.prog);
      var state = String(row.state == null ? '' : row.state);
      var label = escapeTopAttr(state ? name + ': ' + state : name);
      return '<span id="status-' + prog + '" role="img" title="' + label + '" aria-label="' + label + '">' + escapeTopStatus(row.status) + escapeTopAlias(row.alias) + '</span> ';
    }).join('');
  }
  function paintTopStatus() {
    var top = document.getElementById('status-on-top');
    if (top) top.innerHTML = renderTopStatus(topRows);
  }
  function updateTopStatus(payload) {
    if (!payload || !payload.array) return;
    topRows = payload.array;
    paintTopStatus();
  }
  function applyStatusRow(row) {
    if (!row || !row.prog) return;
    // This loop is spelled !==, not a less-than: a text parser
    // reading the page took that one for a tag and lost the
    // editor words that follow the chrome (issue 725). Other
    // less-thans stand in this script (the h.length one above)
    // and are not claimed away; the length cannot move inside this
    // loop, so the two spellings run identically.
    for (var i = 0; i !== topRows.length; i++) {
      if (topRows[i].prog === row.prog) { topRows[i] = row; paintTopStatus(); return; }
    }
    topRows.push(row);
    paintTopStatus();
  }
  // Issue 547: the bridge standing is shown, never silent.
  // A browser refuses an expired or untrusted wss certificate
  // before JavaScript sees a reason, so the page shows
  // disconnected, not why; a successful open clears it.
  D2WS.onstate(function(state) {
    var node = document.getElementById('bridge-disconnected');
    if (!node) return;
    if (state === 'disconnected') node.hidden = false;
    else if (state === 'open' || state === 'reconnected' || state === 'closed') node.hidden = true;
  });
  D2WS.connect({ port: __WS_PORT__ });
  D2WS.subscribe('ws:collectors', function(frame) {
    var payload = frame && frame.json;
    if (!payload) return;
    if (payload.array) updateTopStatus(payload);
    else applyStatusRow(payload);
  });
  function pad(value) {
    return String(value).padStart(2, '0');
  }
  function updateDateTime() {
    var node = document.getElementById('status-datetime');
    if (!node) return;
    var now = new Date();
    node.textContent = now.getFullYear() + '-' +
      pad(now.getMonth() + 1) + '-' +
      pad(now.getDate()) + ' ' +
      pad(now.getHours()) + ':' +
      pad(now.getMinutes()) + ':' +
      pad(now.getSeconds());
  }
  updateDateTime();
  setInterval(updateDateTime, 1000);
})();
</script>
HTML
    $script_html =~ s/__WS_PORT__/$ws_port/;
    return q{}
      if $identity_in_caller
      && $share_html eq '' && $nav_html eq ''
      && $right_html eq '' && $script_html eq '';
    # flex-wrap:wrap lets the two columns stack instead of being squeezed onto
    # one line, and min-width:0 lets each of them shrink below its min-content
    # width, so a narrow phone viewport never gains a horizontal scrollbar.
    return sprintf <<'HTML', $share_html, $nav_html, $right_html, $script_html;
<div class="dd-top-chrome" style="display:flex;flex-wrap:wrap;justify-content:space-between;gap:16px;align-items:flex-start;margin-bottom:16px;padding-bottom:12px;border-bottom:1px solid #ddd3c2">
  <div style="min-width:0">
    %s
    %s
  </div>
  %s
</div>
%s
HTML
}

# _top_context_html($page, $options)
# Builds the old-style top-right user, host, and date context line for browser chrome.
# Input: page document object and the chrome options hash
# reference; under identity_in_caller the user span is the
# caller's (issue 686) and only host and date stand here.
# Output: HTML snippet string.
sub _top_context_html {
    my ( $self, $page, $options ) = @_;
    $options ||= {};
    my $ctx = $page->{meta}{request_context} || {};
    my $user = (
        ( $ctx->{tier} || '' ) eq 'helper' && ( $ctx->{username} || '' ) ne ''
    ) ? $ctx->{username} : ( $ENV{USER} || eval { getpwuid($<) } || 'user' );
    my $host = $ctx->{host} || '';
    if ( substr( $host, 0, 7 ) eq 'http://' ) {
        substr( $host, 0, 7, q{} );
    }
    elsif ( substr( $host, 0, 8 ) eq 'https://' ) {
        substr( $host, 0, 8, q{} );
    }
    my $path_start = index( $host, '/' );
    substr( $host, $path_start ) = q{} if $path_start >= 0;
    my ( $host_only, $port ) = split /:/, $host, 2;
    my $machine_ip = $self->_machine_ip || $host_only || $ctx->{remote_addr} || '127.0.0.1';
    my $host_href = 'http://' . $machine_ip . ( defined $port && $port ne '' ? ':' . $port : '' );
    my $now = strftime '%Y-%m-%d %H:%M:%S', localtime;
    my $user_html = $options->{identity_in_caller}
      ? q{}
      : sprintf q{<span class="user-name-and-icon">&#128129;&#127996; %s</span> },
        _escape_html($user);
    return sprintf q{%s<span id="status-server">&#128187; <a href="%s">%s</a></span> &#128467; <span id="status-datetime">%s</span><br>},
      $user_html,
      _escape_html_attr($host_href),
      _escape_html($machine_ip),
      _escape_html($now);
}

# _machine_ip()
# Discovers the preferred machine IPv4 address, preferring VPN-style interfaces
# before other global addresses. Reuses a short-lived worker-local result so each
# page request does not scan PATH and execute host network tools; expiry lets a
# long-lived worker notice interface changes without restarting the dashboard.
# Input: none.
# Output: IPv4 address string or undef when unavailable.
sub _machine_ip {
    my ($self) = @_;
    my $now = time;
    my $cache = $self->{_machine_ip_cache};
    if ( ref($cache) eq 'HASH'
        && ref( $cache->{candidates} ) eq 'ARRAY'
        && defined $cache->{expires_at}
        && $cache->{expires_at} > $now ) {
        return $cache->{candidates}[0];
    }

    my @candidates = $self->_ip_candidates;
    $self->{_machine_ip_cache} = {
        candidates => \@candidates,
        expires_at => $now + $MACHINE_IP_CACHE_TTL_SECONDS,
    };
    return $candidates[0] if @candidates;
    return;
}

# _ip_candidates()
# Collects candidate machine IPv4 addresses from system network interfaces.
# Input: none.
# Output: ordered list of IPv4 address strings.
sub _ip_candidates {
    my ($self) = @_;
    my @pairs = $self->_ip_interface_pairs;
    my @vpn;
    my @preferred;
    my @other;
    for my $pair (@pairs) {
        push @other, $pair->{ip};
        push @vpn, $pair->{ip} if $pair->{iface} =~ /^(?:tun|tap|ppp|utun|wg|vpn)/i;
        push @preferred, $pair->{ip} if $pair->{iface} =~ /^(?:eth|en|wlan|wl)/i;
    }
    my %seen;
    return grep { !$seen{$_}++ } ( @vpn, @preferred, @other );
}

# _ip_interface_pairs()
# Reads active global IPv4 interface/address pairs using native host commands.
# Windows tries ipconfig after ip; Unix skips that Windows-only command and
# falls back directly to ifconfig.
# Input: none.
# Output: list of hashes with iface and ip keys.
sub _ip_interface_pairs {
    my ($self) = @_;
    my @pairs = $self->_ip_pairs_from_ip;
    return @pairs if @pairs;
    if ( is_windows() ) {
        @pairs = $self->_ip_pairs_from_ipconfig;
        return @pairs if @pairs;
    }
    return $self->_ip_pairs_from_ifconfig;
}

# _ip_pairs_from_ip()
# Reads IPv4 interface/address pairs using the `ip` command when available.
# Input: none.
# Output: list of hashes with iface and ip keys.
sub _ip_pairs_from_ip {
    my ($self) = @_;

    # DD-597: system() below mutates the caller's global $? as a side
    # effect; without this guard that stays set in the caller's process
    # after this sub returns - a query function must not decide its
    # caller's exit status.
    local $?;
    # Resolve first, then execute the resolved absolute path: a bare name
    # handed to system() is resolved by CreateProcess on Windows, which
    # only appends .exe, so a .cmd on PATH is invisible to it - the t/08
    # fake ipconfig.cmd never ran and the real System32 ipconfig.exe
    # answered instead (micro t/997 proved it). Resolving through
    # command_in_path, which expands PATHEXT, finds the .cmd, and the
    # absolute path runs it through cmd (the t/09 _taskkill_command
    # pattern). No fallback: when the command is absent the helper
    # returns no addresses, as the t/101/t/105 absence tests pin.
    my $command = command_in_path('ip');
    return () if !defined $command || $command eq '';
    # IP discovery is best effort: a capture failure (for example a bad
    # file descriptor being duplicated while the caller renders a page)
    # must not kill the render, so fall back to no addresses and let the
    # caller use the host or loopback address instead.
    my ( $stdout, undef, $exit_code ) = eval {
        capture {
            system $command, '-o', '-4', 'addr', 'show', 'up', 'scope', 'global';
            return $? >> 8;
        };
    };
    return () if $@;
    return () if $exit_code != 0 || !defined $stdout || $stdout eq '';
    my @pairs;
    for my $line ( split /\n/, $stdout ) {
        next if $line !~ /^\d+:\s+([^ ]+)\s+inet\s+(\d+\.\d+\.\d+\.\d+)\//;
        push @pairs, { iface => $1, ip => $2 };
    }
    return @pairs;
}

# _ip_pairs_from_ipconfig()
# Reads IPv4 interface/address pairs using Windows ipconfig output when available.
# Input: none.
# Output: list of hashes with iface and ip keys.
sub _ip_pairs_from_ipconfig {
    my ($self) = @_;

    # DD-597: system() below mutates the caller's global $? as a side
    # effect; without this guard that stays set in the caller's process
    # after this sub returns - a query function must not decide its
    # caller's exit status.
    local $?;
    # Resolve first, then execute the resolved absolute path - same
    # CreateProcess/PATHEXT split as _ip_pairs_from_ip (t/08, micro
    # t/997); no fallback when the command is absent.
    my $command = command_in_path('ipconfig');
    return () if !defined $command || $command eq '';
    # Same best-effort guard as _ip_pairs_from_ip: a capture failure
    # must not kill the caller (this is the call that killed t/105
    # after 387 passing subtests when the descriptor was unusable).
    my ( $stdout, undef, $exit_code ) = eval {
        capture {
            system $command;
            return $? >> 8;
        };
    };
    return () if $@;
    return () if $exit_code != 0 || !defined $stdout || $stdout eq '';
    my @pairs;
    my $iface = '';
    for my $line ( split /\n/, $stdout ) {
        if ( $line =~ /^\S.*adapter\s+(.+?):\s*$/i ) {
            $iface = $1;
            next;
        }
        next if $iface eq '';
        next if $line !~ /IPv4[^:]*:\s*(\d+\.\d+\.\d+\.\d+)/i;
        my $ip = $1;
        next if $ip =~ /^127\./;
        push @pairs, { iface => $iface, ip => $ip };
    }
    return @pairs;
}

# _ip_pairs_from_ifconfig()
# Reads IPv4 interface/address pairs using `ifconfig` as a fallback on systems without `ip`.
# Input: none.
# Output: list of hashes with iface and ip keys.
sub _ip_pairs_from_ifconfig {
    my ($self) = @_;

    # DD-597: system() below mutates the caller's global $? as a side
    # effect; without this guard that stays set in the caller's process
    # after this sub returns - a query function must not decide its
    # caller's exit status.
    local $?;
    # Resolve first, then execute the resolved absolute path - same
    # CreateProcess/PATHEXT split as _ip_pairs_from_ip (t/08, micro
    # t/997); no fallback when the command is absent.
    my $command = command_in_path('ifconfig');
    return () if !defined $command || $command eq '';
    # Same best-effort guard as _ip_pairs_from_ip: a capture failure
    # must not kill the caller.
    my ( $stdout, undef, $exit_code ) = eval {
        capture {
            system $command;
            return $? >> 8;
        };
    };
    return () if $@;
    return () if $exit_code != 0 || !defined $stdout || $stdout eq '';
    my @pairs;
    my $iface = '';
    for my $line ( split /\n/, $stdout ) {
        if ( $line =~ /^([A-Za-z0-9._:-]+):\s/ ) {
            $iface = $1;
            next;
        }
        next if $iface eq '';
        next if $line !~ /\binet\s+(?:addr:)?(\d+\.\d+\.\d+\.\d+)/;
        my $ip = $1;
        next if $ip =~ /^127\./;
        push @pairs, { iface => $iface, ip => $ip };
    }
    return @pairs;
}

# _escape_top_status($text)
# Escapes one collector status for the page chrome (issue 544):
# collector data is text, never markup, with the one restoration
# being the product's own icon shape - an anchored numeric
# character reference, decimal or lowercase-x hex, semicolon
# required. A character reference parses as a character, so even
# a hostile one cannot become an element or a handler. The header
# script's escapeTopStatus is the twin of this rule.
# Input: raw status text, possibly undefined.
# Output: escaped status string.
sub _escape_top_status {
    my ($text) = @_;
    my $escaped = _escape_html($text);
    $escaped =~ s/&amp;(#(?:[0-9]+|x[0-9a-fA-F]+);)/&$1/g;
    return $escaped;
}

# _escape_top_alias($text)
# An alias that is nothing but numeric character references,
# every one naming a real character (1 to 0x10FFFF, surrogates
# refused), renders as those characters - the product's whale
# alias. Anything else is text, escaped whole. Twin of the
# header script's escapeTopAlias.
# Input: raw alias text, possibly undefined.
# Output: escaped alias string.
sub _escape_top_alias {
    my ($text) = @_;
    $text = '' if !defined $text;
    if ( $text =~ /\A(?:&#(?:[0-9]+|x[0-9a-fA-F]+);)+\z/ ) {
        my @cps;
        while ( $text =~ /&#(?:x([0-9a-fA-F]+)|([0-9]+));/g ) {
            push @cps, defined $1 ? hex($1) : $2;
        }
        return $text
          if @cps
          && !grep { $_ < 1 || $_ > 0x10FFFF || ( $_ >= 0xD800 && $_ <= 0xDFFF ) } @cps;
    }
    return _escape_html($text);
}

# _top_status_element($row)
# Renders one top-bar indicator element (issue 741), the exact twin of
# the header script's renderTopStatus element: percent-encoded id (UTF-16
# code units, as the script's charCodeAt), role img, and title and
# aria-label identical - "<name>: <state>", or the name alone when the
# server state is empty. Attribute text is escaped with no numeric
# reference restored; visible icon and alias keep the 544 rules.
# Input: page-header row hash reference.
# Output: span element string.
sub _top_status_element {
    my ($row) = @_;
    $row = {} if ref($row) ne 'HASH';
    my $name  = defined $row->{prog}  && !ref( $row->{prog} )  ? $row->{prog}  : '';
    my $state = defined $row->{state} && !ref( $row->{state} ) ? $row->{state} : '';
    my $prog  = $name;
    $prog =~ s/([^A-Za-z0-9_.-])/_top_id_escape($1)/ge;
    my $label = _escape_html( $state ne '' ? "$name: $state" : $name );
    $label =~ s/"/&quot;/g;
    return
        '<span id="status-' . $prog
      . '" role="img" title="' . $label
      . '" aria-label="' . $label . '">'
      . _escape_top_status( $row->{status} )
      . _escape_top_alias( $row->{alias} )
      . '</span>';
}

# _top_id_escape($char)
# Percent-escapes one character as the header script does: one escape
# per UTF-16 code unit, at least two upper-case hex digits.
# Input: single character.
# Output: percent escape string.
sub _top_id_escape {
    my ($char) = @_;
    my $cp = ord $char;
    my @units = $cp > 0xFFFF
      ? ( 0xD800 + ( ( $cp - 0x10000 ) >> 10 ), 0xDC00 + ( ( $cp - 0x10000 ) & 0x3FF ) )
      : ($cp);
    return join '', map { sprintf '%%%02X', $_ } @units;
}

# _prompt_summary()
# Renders the older page-header indicator summary for page chrome without
# copying the payload array or building a second intermediate list. Reuses the
# rendered scalar only after collector and indicator freshness validation.
# Input: none.
# Output: short status strip string.
sub _prompt_summary {
    my ($self) = @_;
    my $cached_summary = $self->{_prompt_summary_cache};
    $cached_summary = undef if ref($cached_summary);
    my $unchanged = 0;
    my $payload = $self->_page_status_payload( \$unchanged, defined $cached_summary ? 1 : 0 );
    return $cached_summary if $unchanged && defined $cached_summary;

    my $summary = join ' ',
      map { _top_status_element($_) }
      @{ $payload->{array} || [] };
    $self->{_prompt_summary_cache} = $summary;
    return $summary;
}

# _page_status_payload($unchanged_ref, $skip_when_unchanged)
# Builds the `/system/status` payload from the indicator store.
# Invalidates cached status and prompt responses whenever the collector
# projection changes or synchronization changes persisted indicator data,
# including when the status route synchronizes first.
# Input: optional scalar reference receiving the sync freshness result, and an
#        optional boolean that allows a caller with a validated cached response
#        to skip building an identical payload. A validated config snapshot
#        retains its canonical collector-job signature between requests.
# Output: hash reference with array, hash, and status maps, or undef when a
#         caller may safely reuse its unchanged serialized response.
sub _page_status_payload {
    my ( $self, $unchanged_ref, $skip_when_unchanged ) = @_;
    $$unchanged_ref = 0 if ref($unchanged_ref) eq 'SCALAR';
    my $indicators = $self->{prompt} ? $self->{prompt}{indicators} : undef;
    return { array => [], hash => {}, status => {} } if !$indicators || !$indicators->can('page_header_payload');
    my $inventory;
    if ( $self->{config} && $self->{config}->can('collectors') ) {
        my $snapshot = $self->_request_config_snapshot;
        my $collector_method = $self->{config}->can('indicator_collectors')
          ? 'indicator_collectors'
          : 'collectors';
        my $collectors;
        if ( $snapshot && ref( $snapshot->{indicator_collectors} ) eq 'ARRAY' ) {
            $collectors = $snapshot->{indicator_collectors};
        }
        elsif ($snapshot) {
            $collectors = $snapshot->{indicator_collectors} = $self->{config}->$collector_method(
            merged_config        => $snapshot->{merged_config},
            skill_config_entries => $snapshot->{skill_config_entries},
            );
        }
        else {
            $collectors = $self->{config}->$collector_method;
        }
        # Issue 753: the collector signature is stored JSON, never
        # the utf8 house encoder - that writes a flagged UTF-8
        # label and its unflagged Latin-1 twin identically, so a
        # swap between standing twins read unchanged and the
        # indicator never updated.
        my $collector_config_valid = 1;
        if ( $self->{config}->can('indicator_collector_config_valid') ) {
            $collector_config_valid = $snapshot
              ? $self->{config}->indicator_collector_config_valid(
                merged_config        => $snapshot->{merged_config},
                skill_config_entries => $snapshot->{skill_config_entries},
              )
              : $self->{config}->indicator_collector_config_valid;
        }
        my $collector_jobs_signature;
        if ( ref($snapshot) eq 'HASH' ) {
            $collector_jobs_signature = $snapshot->{indicator_collectors_signature};
            if ( !defined $collector_jobs_signature ) {
                $collector_jobs_signature = json_encode_stored($collectors);
                $snapshot->{indicator_collectors_signature} = $collector_jobs_signature;
            }
        }
        else {
            $collector_jobs_signature = json_encode_stored($collectors);
        }
        my $previous_collector_jobs_signature = $self->{_collector_jobs_signature};
        my $collector_projection_changed = 0;
        if ( !defined $previous_collector_jobs_signature
            || $previous_collector_jobs_signature ne $collector_jobs_signature )
        {
            $collector_projection_changed = 1;
            delete $self->{_status_body_json_cache};
            delete $self->{_prompt_summary_cache};
            $self->{_collector_jobs_signature} = $collector_jobs_signature;
            $$unchanged_ref = 0 if ref($unchanged_ref) eq 'SCALAR';
        }
        if ( !$collector_config_valid ) {
            # A malformed declaration is not an explicit deletion. Keep only
            # managed rows from the last valid projection, including a truly
            # empty projection, while reading unmanaged indicators afresh so
            # their independent updates keep flowing through both status
            # surfaces. If no valid projection has been observed yet, current
            # managed rows are the conservative baseline.
            my @current_inventory = $indicators->list_indicators;
            my $last_valid = $self->{_last_valid_collector_inventory};
            my $managed_source = ref($last_valid) eq 'ARRAY'
              ? $last_valid
              : \@current_inventory;
            my @managed = grep { ref($_) eq 'HASH' && $_->{managed_by_collector} }
              @{$managed_source};
            my @unmanaged = grep { ref($_) eq 'HASH' && !$_->{managed_by_collector} }
              @current_inventory;
            $inventory = [ $indicators->_sort_indicators( @managed, @unmanaged ) ];
        }
        else {
            my $sync = $indicators->sync_collectors(
                $collectors,
                return_indicators            => 1,
                return_unchanged             => 1,
                skip_indicators_if_unchanged => $skip_when_unchanged && !$collector_projection_changed ? 1 : 0,
                collector_jobs_signature    => $collector_jobs_signature,
            );
            if ( ref($sync) eq 'HASH' ) {
                my $sync_unchanged = $sync->{unchanged} && !$collector_projection_changed ? 1 : 0;
                $$unchanged_ref = $sync_unchanged if ref($unchanged_ref) eq 'SCALAR';
                delete $self->{_prompt_summary_cache} if !$sync_unchanged;
            }
            $inventory = $sync->{indicators} if ref($sync) eq 'HASH' && ref($sync->{indicators}) eq 'ARRAY';
        }
        # Issue 548: no indicator collector configured is a
        # truly empty collector set, not the standing records
        # an empty sync returns. Managed collector indicators
        # left on disk by a deletion of every collector must
        # not draw again; indicators nobody's collector
        # manages stand untouched.
        if ( $collector_config_valid && ref($collectors) eq 'ARRAY' && !@{$collectors} && defined $inventory ) {
            $inventory = [ grep { ref($_) ne 'HASH' || !$_->{managed_by_collector} } @{$inventory} ];
        }
        if ( $collector_config_valid && ref($inventory) eq 'ARRAY' ) {
            $self->{_last_valid_collector_inventory} = [ @{$inventory} ];
        }
        # Issue 871: the payload builder reads the system menu
        # helper's standing before it moves a macmenu collector,
        # so a helper starting or exiting changes the payload even
        # when the collector projection and the indicator files
        # stand unchanged. The standing value joins the freshness
        # verdict here, where both cached readers take it - the
        # status body and the prompt summary: a flip reads changed
        # exactly once, and a standing that holds keeps the cached
        # responses serving.
        my $helper_standing = Developer::Dashboard::Platform::system_menu_helper_standing();
        if ( !defined $self->{_status_helper_standing}
            || $self->{_status_helper_standing} != $helper_standing )
        {
            $self->{_status_helper_standing} = $helper_standing;
            $$unchanged_ref = 0 if ref($unchanged_ref) eq 'SCALAR';
            delete $self->{_status_body_json_cache};
            delete $self->{_prompt_summary_cache};
        }
        return undef
          if $skip_when_unchanged
          && ref($unchanged_ref) eq 'SCALAR'
          && $$unchanged_ref;
    }
    # Issue 294: the payload builder applies the prompt rule for
    # macmenu-moved indicators, so every path that draws on this
    # payload - the server render, the live repaint's snapshot and
    # single rows, and the /system/status route - needs the platform
    # supplied the way the product derives it elsewhere: the mapping
    # the menu worker uses, from the interpreter's own platform name.
    my $platform = $^O eq 'darwin' ? 'macos'
      : $^O eq 'MSWin32' ? 'windows'
      : $^O eq 'linux'   ? 'ubuntu'
      : 'unsupported';
    return defined $inventory
      ? $indicators->page_header_payload( indicators => $inventory, platform => $platform )
      : $indicators->page_header_payload( platform => $platform );
}

# _session_cookie($session_id, $secure)
# Builds the Set-Cookie header value for a dashboard session.
# Input: session id string, and an optional boolean secure flag that appends the
#        Secure attribute when the request arrived over HTTPS.
# Output: cookie header string.
sub _session_cookie {
    my ( $session_id, $secure ) = @_;
    my $cookie = "dashboard_session=$session_id; Path=/; HttpOnly; SameSite=Strict";
    $cookie .= '; Secure' if $secure;
    return $cookie;
}

# _request_is_secure()
# Reports whether the current request is being served over HTTPS/TLS.
# The dashboard only ever serves real HTTPS traffic through its SSL front-proxy,
# which marks backend worker processes with DEVELOPER_DASHBOARD_SSL_PROXIED; plain
# HTTP (loopback) serving never sets that flag.
# Input: none.
# Output: boolean true when the request arrived over HTTPS, false for plain HTTP.
sub _request_is_secure {
    return $ENV{DEVELOPER_DASHBOARD_SSL_PROXIED} ? 1 : 0;
}

# _expired_session_cookie()
# Builds a Set-Cookie header that expires the dashboard session cookie.
# Input: none.
# Output: cookie header string.
sub _expired_session_cookie {
    return 'dashboard_session=; Path=/; HttpOnly; SameSite=Lax; Max-Age=0';
}

# _serve_static_file($type, $filename)
# Serves static files from the public directory (js, css, others).
# Input: $type (js, css, or others), $filename (requested filename).
# Output: array reference of status code, content type, body.
sub _serve_static_file {
    my ( $self, $type, $filename ) = @_;
    return $self->_serve_static_file_from_roots( $type, $filename, $self->_static_file_roots($type) );
}

# _serve_static_file_from_roots($type, $filename, @roots)
# Serves one static file from an explicit ordered list of public roots.
# Input: asset type string, relative filename, and candidate directory roots.
# Output: array reference of status code, content type, and body.
sub _serve_static_file_from_roots {
    my ( $self, $type, $filename, @public_roots ) = @_;

    # Prevent directory traversal attacks
    return [ 400, 'text/plain; charset=utf-8', "Bad Request\n" ]
        if $filename =~ /\.\./;

    my $file_path = '';
    for my $public_dir (@public_roots) {
        my $candidate = File::Spec->catfile( $public_dir, $filename );
        my $real_path = File::Spec->rel2abs($candidate);
        if (is_windows()) {
            # rel2abs uses native backslashes on Windows; a forward-slash-only
            # suffix check rejects every legitimate child file as a 404.
            # The later realpath containment guard still checks symlinks.
            my $root_path = File::Spec->rel2abs($public_dir);
            my ( $file_cmp, $root_cmp ) = ( lc $real_path, lc $root_path );
            $file_cmp =~ s{\\}{/}g;
            $root_cmp =~ s{\\}{/}g;
            $root_cmp =~ s{/$}{} if $root_cmp ne '/';
            next if index( $file_cmp, $root_cmp . '/' ) != 0;
        }
        else {
            my $quoted_public = quotemeta($public_dir);
            next if $real_path !~ /^$quoted_public(?:\/|\z)/;
        }
        next if !-f $candidate || !_file_is_readable($candidate);
        $file_path = $candidate;
        last;
    }
    return [ 404, 'text/plain; charset=utf-8', "Not Found\n" ] if $file_path eq '';

    return $self->_serve_static_file_at_path( $type, $filename, $file_path, '', \@public_roots );
}

# _skill_ajax_file_path($skill_name, $ajax_file)
# Resolves one layered skill-local dashboards/ajax file path through the skill dispatcher.
# Input: skill name string and relative ajax file name.
# Output: absolute file path string or empty string.
sub _skill_ajax_file_path {
    my ( $self, $skill_name, $ajax_file ) = @_;
    return '' if !defined $skill_name || $skill_name eq '' || !defined $ajax_file || $ajax_file eq '';
    return $self->_skill_dispatcher->skill_ajax_file_path( $skill_name, $ajax_file ) || '';
}

# _skill_static_file_path($skill_name, $type, $file)
# Resolves one layered skill-local dashboards/public asset path through the skill dispatcher.
# Input: skill name string, asset type string, and relative file path.
# Output: absolute file path string or empty string.
sub _skill_static_file_path {
    my ( $self, $skill_name, $type, $file ) = @_;
    return '' if (!defined $skill_name || $skill_name eq '') || !$type || !defined $file || $file eq '';
    return $self->_skill_dispatcher->skill_static_file_path( $skill_name, $type, $file ) || '';
}

# _static_file_roots($type)
# Returns candidate public directories for static file serving in lookup order.
# Cached per instance and type (DD-622): a cheap key is recomputed on every
# call from the same inputs the root list depends on, and the expensive
# root-building walk only reruns when that key changes - matching the
# cache-key pattern File.pm/Folder.pm use for their config-alias caches.
# Input: asset type string such as js, css, or others.
# Output: ordered list of directory path strings.
sub _static_file_roots {
    my ( $self, $type ) = @_;

    my $paths = $self->{pages} && ref( $self->{pages} ) eq 'Developer::Dashboard::PageStore'
      ? $self->{pages}{paths}
      : undef;
    my @runtime_roots    = $paths ? $paths->runtime_roots    : ();
    my @dashboards_roots = $paths ? $paths->dashboards_roots : ();
    my $home = Developer::Dashboard::PathRegistry::_resolved_home_from_env() || '/root';
    my $home_paths = Developer::Dashboard::PathRegistry->new( home => $home );
    my $normalized_home = $home_paths->home;
    my $cache_key = join "\n", $type, $normalized_home, @runtime_roots, @dashboards_roots;

    my $cache = $self->{_static_file_roots_cache} ||= {};
    return @{ $cache->{$type}{roots} }
      if $cache->{$type} && $cache->{$type}{key} eq $cache_key;

    my @roots;
    my %seen;
    for my $runtime_root (@runtime_roots) {
        my $root = File::Spec->catdir( $runtime_root, 'dashboard', 'public', $type );
        push @roots, $root if !$seen{$root}++;
    }
    for my $dashboards_root (@dashboards_roots) {
        my $root = File::Spec->catdir( $dashboards_root, 'public', $type );
        push @roots, $root if !$seen{$root}++;
    }

    my $home_root = $home_paths->home_path( '.developer-dashboard', 'dashboard', 'public', $type );
    push @roots, $home_root if !$seen{$home_root}++;

    $cache->{$type} = { key => $cache_key, roots => \@roots };
    return @roots;
}

# _static_path_contained($file_path, $allowed_roots)
# Asserts that one resolved static asset path still lives beneath an allowed
# public root after symlinks and parent-directory components are resolved,
# denying by default when no allowed roots are supplied. Comparison folds case
# on Windows runtimes and normalizes separators, mirroring the saved-page
# containment assertion.
# Input: resolved candidate file path string and array reference of allowed
# root directory path strings.
# Output: boolean true when the resolved path is inside one existing allowed
# root, otherwise false.
sub _static_path_contained {
    my ( $file_path, $allowed_roots ) = @_;
    return 0 if ref($allowed_roots) ne 'ARRAY';
    my $path_real = -e $file_path ? abs_path($file_path) : undef;
    return 0 if !defined $path_real;
    for my $root ( @{$allowed_roots} ) {
        next if !defined $root || $root eq '';
        my $root_real = -d $root ? abs_path($root) : undef;
        next if !defined $root_real;
        my ( $path_cmp, $root_cmp ) = ( $path_real, $root_real );
        if ( is_windows() ) {
            $path_cmp = lc $path_cmp;
            $root_cmp = lc $root_cmp;
        }
        $path_cmp =~ s{\\}{/}g;
        $root_cmp =~ s{\\}{/}g;
        return 1 if index( $path_cmp, $root_cmp . '/' ) == 0;
    }
    return 0;
}

# _serve_static_file_at_path($type, $filename, $file_path, $default_type, $allowed_roots)
# Serves one already-resolved static file path after the caller has chosen the
# lookup source, refusing any resolved path that escapes the caller's allowed
# public roots. Missing, unreadable, or permission-denied paths return 404;
# unexpected operating-system open failures remain visible as 500 responses.
# Input: asset type string, request filename string, resolved file path string,
# optional explicit mime type override, and array reference of allowed root
# directories the resolved path must stay inside.
# Output: array reference of status code, content type, and body.
sub _serve_static_file_at_path {
    my ( $self, $type, $filename, $file_path, $default_type, $allowed_roots ) = @_;
    return [ 404, 'text/plain; charset=utf-8', "Not Found\n" ]
      if !defined $file_path || $file_path eq '' || !-f $file_path || !_file_is_readable($file_path);
    return [ 404, 'text/plain; charset=utf-8', "Not Found\n" ]
      if !_static_path_contained( $file_path, $allowed_roots );
    my $content_type = defined $default_type && $default_type ne ''
      ? _ajax_content_type($default_type)
      : $self->_get_content_type( $type, $filename );
    my ( $fh, $open_error ) = _open_static_file($file_path);
    if ( !$fh ) {
        return [ 404, 'text/plain; charset=utf-8', "Not Found\n" ]
          if $open_error == EACCES || $open_error == EPERM;
        return [ 500, 'text/plain; charset=utf-8', "Internal Server Error\n" ];
    }
    my $content = do { local $/; <$fh> };
    close $fh;
    return [ 200, $content_type, $content ];
}

# _open_static_file($path)
# Opens one already-validated static asset without converting operating-system
# permission failures into a server error that reveals the file exists.
# Input: absolute static-file path string.
# Output: filehandle and zero on success, or undef and numeric errno on failure.
sub _open_static_file {
    my ($path) = @_;
    open my $fh, '<', $path or return ( undef, 0 + $! );
    return ( $fh, 0 );
}

# _get_content_type($type, $filename)
# Determines the MIME type based on file type and extension.
# Input: $type (js, css, or others), $filename (requested filename).
# Output: MIME type string.
sub _get_content_type {
    my ( $self, $type, $filename ) = @_;

    if ( $type eq 'js' ) {
        return 'application/javascript; charset=utf-8';
    }
    elsif ( $type eq 'css' ) {
        return 'text/css; charset=utf-8';
    }
    elsif ( $filename =~ /\.json$/i ) {
        return 'application/json; charset=utf-8';
    }
    elsif ( $filename =~ /\.xml$/i ) {
        return 'application/xml; charset=utf-8';
    }
    elsif ( $filename =~ /\.txt$/i ) {
        return 'text/plain; charset=utf-8';
    }
    elsif ( $filename =~ /\.html?$/i ) {
        return 'text/html; charset=utf-8';
    }
    elsif ( $filename =~ /\.svg$/i ) {
        return 'image/svg+xml';
    }
    elsif ( $filename =~ /\.png$/i ) {
        return 'image/png';
    }
    elsif ( $filename =~ /\.jpe?g$/i ) {
        return 'image/jpeg';
    }
    elsif ( $filename =~ /\.gif$/i ) {
        return 'image/gif';
    }
    elsif ( $filename =~ /\.webp$/i ) {
        return 'image/webp';
    }
    elsif ( $filename =~ /\.ico$/i ) {
        return 'image/x-icon';
    }
    else {
        return 'application/octet-stream';
    }
}

1;

__END__

=encoding UTF-8

=head1 NAME

Developer::Dashboard::Web::App - local web application for Developer Dashboard

=head1 SYNOPSIS

  my $app = Developer::Dashboard::Web::App->new(
      auth     => $auth,
      pages    => $pages,
      sessions => $sessions,
  );

=head1 DESCRIPTION

This module handles the browser-facing dashboard routes, helper login flow,
page rendering modes, and page/action execution endpoints. It also provides
static file serving for JavaScript, CSS, and other assets from the public
directory structure (~/.developer-dashboard/dashboard/public/{js,css,others}).
The browser tab icon at C</favicon.ico> is served from the same layered
C<others> roots with a bundled fallback, and resolves before the authorization
gate because browsers request it implicitly on every page load.

Cross-site request forgery defense: every state-changing request (POST, PUT,
DELETE, PATCH) passes one origin check before any trust-tier dispatch. When
the request carries an C<Origin> header (or, absent that, a C<Referer>), its
authority must equal the request's own C<Host> header whole, or name a
trusted local alias, on C<Host>'s effective port where a C<Host> stands - a
numeric loopback literal, the localhost hostname family, or a configured
C<web.ssl_subject_alt_names> entry, the same alias name semantics the
loopback-admin trust check applies, with the port judged here and not there.
Where a C<Host> stands a name alone is never this dashboard: another
service on another localhost port is foreign. An absent port, in the source or in C<Host>, is the source
scheme's default (80 for C<http> and C<ws>, 443 for C<https> and C<wss>),
never any port, and on the alias road a malformed port, a port outside 1 to
65535, or an absent port under a scheme with no default here is refused
rather than guessed. The scheme is not judged past its default port.
With no C<Host> at all no port comparison is made and a parseable
source naming a trusted local alias counts on the name alone, the
headerless shape; a browser request carries C<Host>.
Anything else, including the opaque
C<Origin: null>, is refused with an empty 403 on every tier: the
loopback-admin shortcut, helper sessions, and the machine API tier alike,
because browsers attach ambient credentials and loopback reachability to
cross-site requests automatically. Requests with neither header keep working,
since non-browser machine clients send neither while browsers always attach
C<Origin> to cross-site state-changing requests. The check also holds behind
the SSL front-proxy, which forwards TLS bytes unmodified, so the backend
compares against the browser's own C<Host> header.

That origin check cannot defend a C<GET>, because browsers omit C<Origin> on
same-origin GETs and a hostile page can drop its C<Referer> with a referrer
policy — yet C</ajax/E<lt>fileE<gt>> runs an operator-written saved handler as
a child process from a plain GET, on a tier that needs no cookie. So the same
choke point additionally refuses, on B<every> method, any request the browser
labelled C<Sec-Fetch-Site: cross-site> or C<same-site>, unless the
accompanying C<Origin>/C<Referer> names this dashboard under that same
rule, a trusted local alias on C<Host>'s effective port included (the
C<localhost>/C<127.0.0.1> pair on the one serving port is one host to the
trust model and two sites to the browser). C<Sec-Fetch-Site> is set by the browser itself and
is a forbidden header name, so page script can neither forge nor suppress it.
Requests carrying no fetch metadata are unaffected, which keeps machine
clients and browsers too old to send it working unchanged.

=head1 METHODS

=head2 new, handle

Construct and dispatch the local web application. C<handle> establishes
request-local path-identity, runtime-layer, installed-skill, web-settings,
merged-config, and Template Toolkit service scopes. Nested page/nav rendering
can reuse one Template Toolkit service for the same ordered include roots
during that request; runtime-layer directory snapshots and path identities are
discarded on return. That snapshot never serves the auth seat:
auth and session roots are re-judged strict on their own road, so
an unjudgeable name is loud or no session there, never a cached
absence. The preferred host-address candidate list is retained on
the worker for five seconds and is refreshed after expiry.

Input: constructor dependencies for C<new>; normalized path, query, method,
headers, body, and remote address for C<handle>.
Output: C<new> returns a Web::App object; C<handle> returns a response array
reference containing status, content type, body, and optional response headers.

=head2 legacy_app_response

Loads a saved C</app/E<lt>idE<gt>> bookmark. Structured bookmark documents
render normally; raw local route bookmarks are forwarded internally with
bookmark and request parameters merged. The legacy
C<E<lt>nameE<gt>.selected.pos> array selection is dead in the shipped
stack, because the query parser only ever produces strings. Raw HTTP(S) URL bookmarks
return a C<302> redirect with the request query appended. Unsupported URL
schemes and malformed targets are rejected. A raw bookmark forwards at most
once in one request, by canonical page identity, so a cycle is refused
C<400 Bookmark cycle> in fixed words while an acyclic chain of any length
stands whole.

Input: saved bookmark id and normalized request metadata.
Output: response array reference of status, content type, body, and optional
headers.

=head2 _machine_ip

Returns the preferred machine IPv4 address for browser chrome, preferring VPN
interfaces before other global addresses. A worker-local candidate list is
reused for five seconds, including an empty result, after which host interface
discovery runs again so network changes become visible.

Input: none.
Output: preferred IPv4 address string, or C<undef> when no address is available.

=head2 _serve_static_file($type, $filename)

Serves static files from the public directory.

Input: $type (js, css, or others subdirectory), $filename (requested filename).
Output: array reference of [status_code, content_type, body].

Security: Prevents directory traversal attacks and verifies files are within
the public directory before serving.

=head2 _static_path_contained($file_path, $allowed_roots)

Package function asserting that one resolved static asset path still lives
beneath an allowed public root after symlinks and parent-directory components
are resolved with C<Cwd::abs_path>, denying by default when no allowed roots
are supplied. Every static-serving entry point passes its lookup roots through
this check before opening a resolved path, including skill-namespaced assets,
whose allowed roots come from the skill dispatcher's layered
C<dashboards/public> trees.

Input: resolved candidate file path string and array reference of allowed root
directory path strings.
Output: boolean true when the resolved path is inside one existing allowed
root, otherwise false.

=head2 _get_content_type($type, $filename)

Determines the MIME type for a file based on its type and extension.

Input: $type (js, css, or others), $filename (requested filename).
Output: MIME type string suitable for Content-Type header.

Supports: JS, CSS, JSON, XML, HTML, SVG, PNG, JPEG, GIF, WebP, ICO, and others.

=for comment FULL-POD-DOC START

=head2 The route methods

C<handle> is the door, and the methods below are the rooms. A route adapter
that owns its own routing calls them directly, which is why they are public, and
why the two a login cannot protect carry their own cross-site check. Each takes
named arguments drawn from the normalised request - C<path>, C<query>,
C<method>, C<headers>, C<body> and C<remote_addr>, plus the route's own captured
values where it has them - and each returns one response array reference of
status code, content type, body and an optional headers hash reference. None of
them writes to a socket. The examples below share one normalised request
and read the response the same way:

  my %request = (
      path => '/', query => '', method => 'GET', body => '',
      headers => { host => '127.0.0.1' }, remote_addr => '127.0.0.1',
  );
  my ( $status, $type, $body, $headers ) = @{ $app->status_response(%request) };

=head2 authorize_request, dispatch_request

C<authorize_request> authenticates one browser request and seeds the per-request
context. The cross-site rejection sits before tier classification, so one
mechanism covers the loopback-admin shortcut, helper sessions and the machine
API tier alike, including for an adapter that calls this method directly. It
returns undef when the request is authorised, and otherwise the response to send
instead: the cross-site refusal, the API refusal, the helper-access-disabled
answer, or the login challenge. C<dispatch_request> routes one already
authorised request to the method below that owns its path, custom skill routes
last, and answers a plain 404 when nothing owns it. A saved-page id that fails
containment is refused before any C</app> route runs.

  my $refusal = $app->authorize_request(%request);
  return $refusal if $refusal;          # undef means authorised
  my $response = $app->dispatch_request(%request);

=head2 login_response, logout_response, authorized_login_redirect_response

C<login_response> executes the helper login submission. The adapter calls it
without authorisation, since a login cannot require a session, so the cross-site
rejection runs here directly: a foreign page must not be able to log a victim
into an attacker-chosen helper account. C<logout_response> carries the same
guard, its route being reachable by a plain GET, and ends the presented
session only: it deletes that one session record - by the presented id
where the record stands but cannot be read, a live record bound to
another address excepted - and expires the cookie, answering 500 by name
where storage refuses the deletion rather than a clean redirect beside a
live session. The helper account is kept and the user's other sessions
stand until expiry or revoke, and no standing account is required, so a
revoked, legacy or gone-account session can still end its own record and
the same account can log in again. The redirect is to the dashboard home
route for the loopback-admin tier and to C</login> otherwise. C<authorized_login_redirect_response> answers a request
that reaches C</login> already authorised, with nothing left to log in to, by
redirecting it to the dashboard home route rather than dead-ending the
loopback-admin tier on a 404. Its arguments are unused; the target is fixed.

  my $login  = $app->login_response(
      %request, method => 'POST', body => $form_body );
  my $logout = $app->logout_response(%request);
  my $home   = $app->authorized_login_redirect_response(%request);  # 302

=head2 root_response, apps_redirect_response, status_response

C<root_response> is the C</> route: a saved index redirect, the blank editor, a
transient instruction, or a page saved from the root, with the editor-disabled
and transient-token refusals applied where they belong. A root request with
C<new_page=1> explicitly opens the blank editor even when a saved C<index> page
exists; an ordinary root request still redirects to that saved page.
C<apps_redirect_response> is the C</apps> compatibility redirect to
C</app/index>. C<status_response> is C</system/status>, the collector and page
status payload as JSON, reusing the cached body when the payload is unchanged.

  my $root   = $app->root_response(%request);
  my $apps   = $app->apps_redirect_response(%request);   # 302 to /app/index
  my $status = $app->status_response(%request);          # JSON body

=head2 legacy_ajax_response, legacy_ajax_file_response, skill_ajax_file_response, prefixed_ajax_file_response

The ajax routes, all of them behind the same allowance check, which refuses a
request the transient rules do not permit rather than running it.
C<legacy_ajax_response> is C</ajax> itself, driven by the query and body
parameters. C<legacy_ajax_file_response> takes an C<ajax_file> name and runs that
saved ajax file. C<skill_ajax_file_response> takes a C<skill_name> and an
C<ajax_file> and runs the layered skill-local file with the child environment
those layers provide, answering 400 for an empty skill name.
C<prefixed_ajax_file_response> takes an C<ajax_path> and decides between them,
preferring the longest matching skill prefix and falling back to the nested
saved file when no skill-local handler exists. Running a handler runs a child
process; that is the side effect these four exist for.

  my $ajax    = $app->legacy_ajax_response(%request);
  my $saved   = $app->legacy_ajax_file_response(
      %request, ajax_file => 'status.pl' );
  my $skill   = $app->skill_ajax_file_response(
      %request, skill_name => 'foo', ajax_file => 'status.pl' );
  my $prefixed = $app->prefixed_ajax_file_response(
      %request, ajax_path => 'foo/status.pl' );

=head2 jquery_js_response, websocket_js_response, marked_js_response, tiff_js_response, favicon_response, loading_image_response

The assets the dashboard serves itself. C<jquery_js_response> and
C<websocket_js_response> read the bundled jQuery and the D2WS browser WebSocket
bridge from the distribution and die if the file cannot be read, since a missing
bundled asset is a broken install and not a 404. C<marked_js_response> and
C<tiff_js_response> are shims, not the libraries: each defines the global a saved
page may reach for, C<marked> with a C<parse> that returns its input unchanged and
C<Tiff> as an empty constructor, so an older page does not fail on a missing
script. Neither renders Markdown or decodes an image. C<favicon_response>
prefers a layered F<others/favicon.ico> override over the bundled icon.
C<loading_image_response> answers C</loading.webp> with a 200, an image content
type and an empty body.

  my $jquery    = $app->jquery_js_response(%request);
  my $websocket = $app->websocket_js_response(%request);
  my $marked    = $app->marked_js_response(%request);   # shim, not Markdown
  my $tiff      = $app->tiff_js_response(%request);     # shim, no decoding
  my $favicon   = $app->favicon_response(%request);
  my $loading   = $app->loading_image_response(%request);  # 200, empty body

=head2 static_file_response, prefixed_static_file_response, skill_static_file_response

C<static_file_response> takes an asset C<type> and C<file> and serves that asset
from the dashboard public tree, the two bundled scripts routed to their own
methods above. C<prefixed_static_file_response> takes the type and the requested
path and prefers the longest matching skill prefix, falling back to the nested
public asset. C<skill_static_file_response> takes a C<skill_name>, a C<type> and
a C<file> and serves the layered skill public asset, 400 for an empty skill name.
Every one of them passes the resolved path through the containment check before
opening it, so a symlink or a parent component cannot walk out of the public
tree.

  my $asset    = $app->static_file_response(
      %request, type => 'css', file => 'app.css' );
  my $prefixed = $app->prefixed_static_file_response(
      %request, type => 'css', file => 'foo/app.css' );
  my $skill    = $app->skill_static_file_response(
      %request, skill_name => 'foo', type => 'css', file => 'app.css' );

=head2 skill_route_response, transient_action_response

C<skill_route_response> takes a C<skill_name> and a C<route> and executes a route
an installed skill provides under its own namespace, answering 400 when either
is empty. C<transient_action_response> is the POST C</action> route for encoded
and token-backed actions; a token-backed action is refused outright when
transient URL tokens are not allowed, rather than being decoded first.

  my $route  = $app->skill_route_response(
      %request, skill_name => 'foo', route => 'report' );
  my $action = $app->transient_action_response(
      %request, method => 'POST', body => $encoded_action );

=head2 page_source_response, page_edit_response, page_edit_post_response, page_action_response

The saved-page routes, each taking the page C<id>. The first three answer the
editor-disabled response when the editor is off. C<page_source_response> returns
the page's raw instruction as plain text, or 404. C<page_edit_response> returns
the editor page, or the missing-page answer. C<page_edit_post_response> takes a
submitted instruction when one was sent, saves it and renders the result, and
otherwise falls back to the editor itself - the one route here that writes a
saved page. The exception is an existing page whose source kind is skill: the
submitted instruction is prepared and rendered, in render mode against the
page's own app path, but never saved, so a successful response there is no
confirmation that the edit was persisted. C<page_action_response> also takes
an C<action_id>, loads the page with its runtime state, prepares it, and runs that named action with
the query and body parameters merged.

  my $source = $app->page_source_response( %request, id => 'welcome' );
  my $editor = $app->page_edit_response( %request, id => 'welcome' );
  my $saved  = $app->page_edit_post_response(
      %request, id => 'welcome', method => 'POST', body => $form_body );
  my $ran    = $app->page_action_response(
      %request, id => 'welcome', action_id => 'refresh' );

=head2 ajax_singleton_stop_response

Terminates one saved-ajax singleton worker, named by the C<singleton> request
parameter, on explicit browser page-lifecycle cleanup. It answers 204 with no
body only on a clean stop verdict - no worker standing, an empty name, or the
worker proven stopped - and 500 as plain text, C<Singleton worker did not
stop>, while a survivor stands or the stop could not be proven clean. A clean
204 is never answered over a worker that did not stop. The trust choice is deliberate: any
caller who passes the normal auth gate, helper, admin or API tier alike, may stop
any singleton by name, including one a different user started. Singleton names
are page-defined identifiers, not per-user secrets, and within this tool's
local-first, small-trusted-circle model that cross-user interference between
authenticated helpers is accepted rather than tracked.

  my $stopped = $app->ajax_singleton_stop_response(
      %request, query => 'singleton=watcher' );   # 204 clean, 500 survivor

=head1 PURPOSE

This module is the main route backend for the browser application. It handles login and logout, saved and transient page render/source/edit routes, status endpoints, saved Ajax endpoints, and the auth checks that decide whether a request is local admin, helper user, API-authorized machine caller, or unauthorized outsider.

=head1 WHY IT EXISTS

It exists because the dashboard browser surface is large and security-sensitive. Centralizing route behavior, auth gating, saved-page handling, Ajax endpoints, layered C<config/api.json> machine auth, and response shaping keeps the product behavior coherent and testable.

=head1 WHEN TO USE

Use this file when changing browser routes, helper login behavior, page render/source/edit flows, saved Ajax endpoints, or the runtime JSON and HTML responses for dashboard workspaces.

The free-form bookmark editor's focus indicators are emitted with the editor
page styles here. Preserve the ordinary 2px blue shadow ring on the whole
C<.editor-block>, including its label and editor surface. In forced-colours
mode, retain the system-colour outline fallback on that wrapper because
browsers may suppress box shadows. The focused regression test checks both
editor views, the CSS selector and declaration parsing, editor-affecting
layout changes, and duplicate outline suppression on the title input.

=head1 HOW TO USE

Construct it with the action runner, auth service, config service, page store, prompt, page resolver, page runtime, and session store, then hand it to the Dancer adapter or PSGI bootstrap. Route-specific behavior belongs here rather than in the transport wrapper.

For each request, C<handle()> lazily captures merged runtime configuration
only when web settings or collector status needs it. Authorization, page chrome,
and status assembly share that request-local snapshot, including its skill
config entries; the snapshot is discarded on return so changes appear on the
next request. Across requests, Linux may use inotify as an invalidation hint;
without that native backend, the app hashes exact config-file content and
checks layered-directory metadata before reusing a snapshot. Same-size edits,
new or removed config files, and directory-layer changes therefore trigger a
fresh merge on Linux, macOS, and Windows. Direct helper calls outside
C<handle()> continue to use fresh configuration reads.

=head1 WHAT USES IT

It is used by C<Developer::Dashboard::Web::DancerApp>, by C<app.psgi>, by the CLI web server wrapper, and by the broad web/browser regression suite that covers routes, auth, Ajax, and workspace behavior.

=head2 DESTROY

Closes the web app's optional saved-nav filesystem watcher during teardown.
With no watcher, or a watcher with no C<close>, it does nothing. A failed
close is emitted as a visible warning naming the backend error, or
C<unknown close failure> when there is none. Returns nothing.

=head1 EXAMPLES

Example 1:

  perl -Ilib -MDeveloper::Dashboard::Web::App -e 1

Do a direct compile-and-load check against the module from a source checkout.

Example 2:

  prove -lv t/03-web-app.t t/08-web-update-coverage.t t/web_app_static_files.t

Run the focused regression tests that most directly exercise this module's behavior.

Example 3:

  HARNESS_PERL_SWITCHES=-MDevel::Cover prove -lr t

Recheck the module under the repository coverage gate rather than relying on a load-only probe.

Example 4:

  prove -lr t

Put any module-level change back through the entire repository suite before release.


=for comment FULL-POD-DOC END

=cut
