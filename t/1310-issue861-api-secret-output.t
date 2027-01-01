# Issue 861 pins: the API registry outputs stop printing the
# stored secret digest, and auth add-user output distinguishes
# create from replace. Ryan's ruling on the ticket (comment
# 8280800333, 1 Jan 2027) seats defect 3 in full and defect 1b
# narrowed: the rotation replace stays sanctioned, the silence
# is the defect. Defects 1a and 2 are gone on master and are
# not pinned here.
#
# Defect 3 surfaces, all rendered by CLI::API: d2 api ls in
# json and table shapes, the add mutation output in json and
# table shapes, and the rm mutation output when it renders the
# standing entry (route removal, json and table). The stored
# secret is the SHA-256 digest of the raw secret; no output
# may carry the digest or the raw secret, and the json entry
# carries no secret field at all. Storage is untouched: the
# internal registry still holds the digest, which is what
# makes this an output-only fix. Help.pm line 20 today
# documents the leak as a warning ("list JSON includes the
# stored secret digest, so do not paste it anywhere"); the
# corrected help text must not carry that claim or warning.
#
# Every negative cell is fenced by a positive control on its
# own surface (Sana's pin attack, FAULT 1, 1 Jan 2027): the
# add table, ls --key json, rm json and rm table surfaces each
# assert they still render their contract - key named, routes
# and change flag reported - so a fix that silences a surface
# instead of redacting it fails the control, not passes.
#
# Defect 1b narrowed: two add-user runs under one name (create,
# then the ruled rotation replace) must produce distinguishable
# output, and the replace output must carry a replace signal
# (a word from replace / rotate / exists / update / already /
# renew). The exact signal word is the implementer's choice;
# these pins judge distinguishability and the presence of a
# signal, not one spelling. The replace still succeeds, the
# stored hash still changes, the new password verifies and
# the old one is refused: the rotation road stands.

use strict;
use warnings;

use Capture::Tiny qw(capture);
use Cwd qw(getcwd);
use Digest::SHA qw(sha256_hex);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use JSON::XS ();
use Test::More tests => 30;

use lib "$Bin/lib";
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Developer::Dashboard::Auth;
use Developer::Dashboard::CLI::API;
use Developer::Dashboard::CLI::Help ();
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PathRegistry;

my $REPO = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
my $JSON = JSON::XS->new->allow_nonref->canonical;

my $orig_cwd = getcwd();

# run_api(@argv)
# Runs one d2 api command in-process, capturing its output.
# Input: raw command argument list.
# Output: (exit_code, captured_stdout, captured_stderr).
sub run_api {
    my (@argv) = @_;
    my ( $out, $err, $exit ) = capture {
        Developer::Dashboard::CLI::API::run_api_command( args => \@argv );
    };
    return ( $exit, $out, $err );
}

# internal_registry()
# Builds the config exactly the way CLI::API builds it and
# returns the effective API registry the web layer reads.
# Input: none (uses the current hermetic HOME and cwd).
# Output: registry hash reference.
sub internal_registry {
    my $home  = $ENV{HOME} || '';
    my $paths = Developer::Dashboard::PathRegistry->new(
        home            => $home,
        workspace_roots => [ grep { -d } map { "$home/$_" } qw(projects src work) ],
        project_roots   => [ grep { -d } map { "$home/$_" } qw(projects src work) ],
    );
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    return Developer::Dashboard::Config->new( files => $files, paths => $paths )
      ->api_registry;
}

# clean_of($text, $digest, $raw)
# True when a text carries neither the stored digest nor the
# raw secret it was derived from.
# Input: output text, digest string, raw secret string.
# Output: boolean.
sub clean_of {
    my ( $text, $digest, $raw ) = @_;
    return index( $text, $digest ) < 0 && index( $text, $raw ) < 0;
}

# =====================================================================
# Defect 3: d2 api outputs. One hermetic HOME, the t/83 shape:
# the deepest layer under the cwd is the writable api.json.
# =====================================================================
{
    my $home = tempdir( CLEANUP => 1 );
    local $ENV{HOME} = $home;
    chdir $home or die "Unable to chdir to $home: $!";

    my $raw    = 'raw-secret-861';
    my $digest = sha256_hex($raw);

    my ( $seed_exit, $add_table_out ) =
      run_api( 'add', '--key', 'ci861', '--secret', $raw, '--route', '/ajax/health' );
    is( $seed_exit, 0, 'premise: api add seeds the key and exits 0' );

    my $stored = internal_registry();
    is( ( $stored->{ci861} || {} )->{secret} || '', $digest,
        'premise: the internal registry stores the SHA-256 digest of the raw secret' );

    ok( clean_of( $add_table_out, $digest, $raw ),
        '(3) the add table output prints neither the stored digest nor the raw secret' )
      or diag("add table output: $add_table_out");

    ok( $add_table_out =~ /ci861/ && $add_table_out =~ m{/ajax/health},
        'control: the add table output still names the key and its route' )
      or diag("add table output: $add_table_out");

    my $raw2    = 'second-secret-861';
    my $digest2 = sha256_hex($raw2);
    my ( undef, $add_json_out ) =
      run_api( 'add', '--key', 'ci862', '--secret', $raw2, '-o', 'json' );
    ok( clean_of( $add_json_out, $digest2, $raw2 ),
        '(3) the add json output prints neither the stored digest nor the raw secret' )
      or diag("add json output: $add_json_out");

    my ( undef, $ls_json ) = run_api( 'ls', '-o', 'json' );
    ok( clean_of( $ls_json, $digest, $raw ),
        '(3) the ls json output prints neither the stored digest nor the raw secret' )
      or diag("ls json output: $ls_json");

    my $ls_payload = $JSON->decode($ls_json);
    my $ls_entry   = ( $ls_payload->{api} || {} )->{ci861} || {};
    ok( !exists $ls_entry->{secret},
        '(3) the ls json entry for the key carries no secret field' )
      or diag("ls json entry: $ls_json");

    my ( undef, $ls_table ) = run_api('ls');
    ok( clean_of( $ls_table, $digest, $raw ),
        '(3) the ls table output prints neither the stored digest nor the raw secret' )
      or diag("ls table output: $ls_table");

    my ( undef, $ls_key_json ) = run_api( 'ls', '--key', 'ci861', '-o', 'json' );
    ok( clean_of( $ls_key_json, $digest, $raw ),
        '(3) the ls --key json output prints neither the stored digest nor the raw secret' )
      or diag("ls --key json output: $ls_key_json");

    my $ls_key_payload = eval { $JSON->decode($ls_key_json) } || {};
    my $ls_key_entry   = ( $ls_key_payload->{api} || {} )->{ci861} || {};
    ok( $ls_key_json =~ /ci861/
          && ( $ls_key_entry->{ajax} || [] )->[0] eq '/ajax/health',
        'control: the ls --key json output still names ci861 and its route' )
      or diag("ls --key json output: $ls_key_json");

    run_api( 'add', '--key', 'ci863', '--secret', $raw, '--route', '/ajax/one', '--route', '/ajax/two' );
    my ( undef, $rm_json ) = run_api( 'rm', '--key', 'ci863', '--route', '/ajax/one', '-o', 'json' );
    ok( clean_of( $rm_json, $digest, $raw ),
        '(3) the rm json mutation output prints neither the stored digest nor the raw secret' )
      or diag("rm json output: $rm_json");

    my $rm_payload = eval { $JSON->decode($rm_json) } || {};
    my $rm_entry   = ( $rm_payload->{api} || {} )->{ci863} || {};
    my @rm_left    = @{ $rm_entry->{ajax} || [] };
    ok( ( $rm_payload->{key} || '' ) eq 'ci863'
          && ( $rm_payload->{changed} || 0 ) == 1
          && grep( { $_ eq '/ajax/two' } @rm_left )
          && !grep( { $_ eq '/ajax/one' } @rm_left ),
        'control: the rm json output still names the key, reports changed=1 and lists the remaining route' )
      or diag("rm json output: $rm_json");

    run_api( 'add', '--key', 'ci864', '--secret', $raw, '--route', '/ajax/one', '--route', '/ajax/two' );
    my ( undef, $rm_table ) = run_api( 'rm', '--key', 'ci864', '--route', '/ajax/one' );
    ok( clean_of( $rm_table, $digest, $raw ),
        '(3) the rm table mutation output prints neither the stored digest nor the raw secret' )
      or diag("rm table output: $rm_table");

    ok( $rm_table =~ /ci864/ && $rm_table =~ m{/ajax/two} && $rm_table !~ m{/ajax/one},
        'control: the rm table output still names the key and the remaining route' )
      or diag("rm table output: $rm_table");

    ok( ( $ls_entry->{ajax} || [] )->[0] eq '/ajax/health' && $ls_json =~ /ci861/,
        'control: ls json still names the key and its route' )
      or diag("ls json output: $ls_json");
    ok( $ls_table =~ /ci861/ && $ls_table =~ m{/ajax/health},
        'control: ls table still names the key and its route' )
      or diag("ls table output: $ls_table");

    my $add_payload = $JSON->decode($add_json_out);
    ok( ( $add_payload->{changed} || 0 ) == 1 && ( $add_payload->{key} || '' ) eq 'ci862',
        'control: the add json output still reports the change and names the key' )
      or diag("add json output: $add_json_out");

    my $after = internal_registry();
    is( ( $after->{ci861} || {} )->{secret} || '', $digest,
        'control: the internal registry still holds the digest after every output (storage untouched)' );
}

# =====================================================================
# Defect 3, Help.pm: the corrected line.
# =====================================================================
{
    my $help = Developer::Dashboard::CLI::Help::help_text('api');
    ok( $help =~ /d2 api/ && $help =~ /api ls/,
        'premise: the api help text renders and documents d2 api ls' )
      or diag("api help: $help");
    ok( $help !~ /includes the stored secret digest/,
        '(3) the api help text no longer claims list JSON includes the stored secret digest' )
      or diag("api help: $help");
    ok( $help !~ /do not paste it anywhere/,
        '(3) the api help text no longer carries the do-not-paste leak warning' )
      or diag("api help: $help");
}

# =====================================================================
# Defect 1b narrowed: add-user create versus replace, through
# the real bin/d2 in a second hermetic HOME (the t/1180 shape).
# =====================================================================
{

    # run_d2(@args)
    # Runs the real d2 CLI as a subprocess against this HOME.
    # Input: d2 argument list.
    # Output: (combined_output, exit_code).
    my $run_d2 = sub {
        my (@args) = @_;
        my $status;
        my ( $stdout, $stderr ) = capture {
            $status = system $^X, '-I' . File::Spec->catdir( $REPO, 'lib' ),
              File::Spec->catfile( $REPO, 'bin', 'd2' ), @args;
        };
        return ( $stdout . $stderr, defined $status ? $status >> 8 : -1 );
    };

    my $home = tempdir( CLEANUP => 1 );
    local $ENV{HOME} = $home;
    chdir $home or die "Unable to chdir to $home: $!";

    my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $auth  = Developer::Dashboard::Auth->new( files => $files, paths => $paths );

    my ( $create_out, $create_exit ) = $run_d2->( 'auth', 'add-user', 'op861', 'first-pass-861' );
    ok( $create_exit == 0 && $create_out =~ /"username"\s*:\s*"op861"/,
        'premise: the first add-user creates the user, exits 0 and names it' )
      or diag("exit $create_exit, output: $create_out");

    my $record = $auth->get_user('op861') || {};
    ok( length( $record->{salt} || '' ) >= 32 && length( $record->{password_hash} || '' ) >= 32,
        'premise: the stored record really holds a salt and a password hash' );
    my $hash_before = $record->{password_hash} || '';

    my ( $replace_out, $replace_exit ) = $run_d2->( 'auth', 'add-user', 'op861', 'second-pass-861' );
    is( $replace_exit, 0,
        'control: the second add-user under the same name still exits 0 (rotation replace sanctioned)' )
      or diag("exit $replace_exit, output: $replace_out");

    ok( $replace_out ne $create_out,
        '(1b) the replace output differs from the create output' )
      or diag("create: $create_out / replace: $replace_out");

    my $signal = qr/replac|rotat|exist|updat|already|renew/i;
    ok( $replace_out =~ $signal,
        '(1b) the replace output carries a replace signal' )
      or diag("replace output: $replace_out");
    ok( $create_out !~ $signal,
        'control: the create output carries no replace signal' )
      or diag("create output: $create_out");

    my $after = $auth->get_user('op861') || {};
    ok( ( $after->{password_hash} || '' ) ne '' && ( $after->{password_hash} || '' ) ne $hash_before,
        'control: the stored password hash changed under the replace' );
    ok( $auth->verify_user( username => 'op861', password => 'second-pass-861' )
          && !$auth->verify_user( username => 'op861', password => 'first-pass-861' ),
        'control: the new password verifies and the old password is refused' );

    my $leaks = sub {
        my ($output) = @_;
        return 1 if $output =~ /"salt"|"password_hash"/;
        for my $rec ( $record, $after ) {
            for my $field (qw(salt password_hash)) {
                my $value = $rec->{$field} || '';
                return 1 if $value ne '' && index( $output, $value ) >= 0;
            }
        }
        return 0;
    };
    ok( !$leaks->($create_out) && !$leaks->($replace_out),
        'control: neither add-user output prints a salt or a password hash, value or field' );
}

chdir $orig_cwd;

__END__

=head1 NAME

t/1310-issue861-api-secret-output.t - pins for issue 861 defects 3 and narrowed 1b

=head1 PURPOSE

Pin the two seated halves of issue 861: no d2 api output (list
json or table, add or rm mutation output) prints the stored
secret digest or the raw secret, the list json entry carries
no secret field, the api help text stops documenting the leak
as a warning, and auth add-user output distinguishes create
from replace while the ruled rotation replace itself stands.

=head1 WHY IT EXISTS

The stored API secret digest is the credential the web layer
checks; printing it in list and mutation output hands it to
anyone who can read a terminal scrollback or a pasted log, and
Help.pm taught operators to treat that as normal. The silent
add-user overwrite is the same class of harm on the auth side:
a script rotating a password and an operator creating an
account could not tell from the output which of the two had
just happened. Without pins both could drift back with no
test naming them.

=head1 WHEN TO USE

Run this file when CLI::API output rendering, the CLI::Help
api entry, or the auth add-user output in _dashboard-core
changes.

=head1 HOW TO USE

Run it with prove from the repository root, with the built
library on the include path:

  prove -Ilib -Iblib/lib -Iblib/arch t/1310-issue861-api-secret-output.t

It drives CLI::API in-process in one hermetic HOME (the t/83
shape) and the real bin/d2 in a second hermetic HOME (the
t/1180 shape). No network, no Jenkins.

=head1 WHAT USES IT

The prove suite runs this file with the rest of t/, beside
t/83 (CLI::API coverage) and t/1180 (session revocation),
whose no-leak guards for the auth user surfaces stand
unchanged.

=head1 EXAMPLES

Master at c337db07c873 fails exactly the twelve defect cells:
the six api output cells, the rm pair, the two help cells and
the two 1b distinguishability cells; every premise and control
passes. A fix that only redacts the list json still fails the
table, add and rm cells; a fix that refuses the second
add-user fails the rotation controls.

=cut
