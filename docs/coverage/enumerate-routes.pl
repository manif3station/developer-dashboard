#!/usr/bin/env perl
# Mechanical enumerator for the HTTP route documentation (issue 588).
#
# Method, stated so the list can be re-derived rather than trusted:
# - A Dancer declaration is a column-0 get/post/put/delete/patch/options/
#   any route in lib/Developer/Dashboard/Web/DancerApp.pm, code only
#   (POD, the __END__ tail and full-line comments removed), with the
#   backend method its block hands to _run_backend or _run_authorized.
# - A dispatch branch is, inside sub dispatch_request in
#   lib/Developer/Dashboard/Web/App.pm and in source order, a return of
#   a $self->... handler call, the _custom_skill_route_response fallback,
#   or the final plain 404 array. The invalid-app-id guard at the top
#   returns a variable, not a handler, so it is named as a guard and
#   never counted as an entry.
# - A route-table entry, the denominator routes-features.md quotes, is
#   a direct Dancer handler that dispatch_request never calls (the
#   pre-dispatch routes), plus each dispatch branch. A Dancer
#   declaration that repeats a dispatch handler, or delegates to
#   dispatch_request itself, is the same entry reached sooner, not a
#   second entry, and is listed only in the declarations table.
# - Reconciliation: where docs/coverage/routes-features.md stands, its
#   numbered HTTP rows must be exactly the derived entries, in order,
#   each row naming the derived handler (the plain 404 naming itself).
#   A mismatch dies, so a stale list cannot pass quietly.
#
# Limits, stated rather than hidden:
# - This is a line scan of two tables as written, not a Perl parser and
#   not a run. A route registered by a loop, a variable pattern, a
#   handler returned through a variable, or a branch spelled over
#   lines this scan does not join would be missed; none stands in the
#   two tables today, and the declarations and branches are printed
#   whole so a reader can see the scan saw them all.
# - Methods actually served are NOT derived. They depend on Dancer2
#   registration (a HEAD twin for get only), the Head middleware,
#   pattern overlap between a specific route and the GET and POST
#   catch-all, and method tests inside dispatch conditions. The
#   conditions are printed verbatim; the served methods in
#   routes-features.md come from the live framework probe named there.
# - Authorisation, resolutions inside a branch, skill
#   lib/Dashboard.pm routes, the SSL redirect, framework 404 and 405,
#   WebSocket, direct handle() and app.psgi are outside these two
#   tables and are not claimed here.
#
# Usage: perl docs/coverage/enumerate-routes.pl [tree]
# Prints the counts the pages quote, both source tables, the derived
# entries, and the reconciliation with routes-features.md.
use strict;
use warnings;

my $tree = $ARGV[0] // '.';

sub slurp { open my $fh, '<', $_[0] or die "$_[0]: $!"; local $/; <$fh> }

sub code_of {
    my ($text) = @_;
    $text =~ s/^__(?:END|DATA)__.*\z//ms;
    $text =~ s/^=[a-z].*?^=cut[^\n]*\n//gms;
    $text =~ s/^=[a-z].*\z//ms;
    $text =~ s/^[ \t]*#[^\n]*\n//gm;
    return $text;
}

sub cell { my $s = shift; $s =~ s/\|/\\|/g; $s =~ s/\s+/ /g; $s }

# --- The Dancer declarations, in source order.
my $dancer = code_of( slurp("$tree/lib/Developer/Dashboard/Web/DancerApp.pm") );
my @declarations;
my @dlines = split /\n/, $dancer;
for ( my $i = 0 ; $i < @dlines ; $i++ ) {
    my ( $methods, $pattern );
    if ( $dlines[$i] =~ /\Aany \[qw\(([^)]+)\)\] => ('[^']*'|qr\{.*\}) => sub \{/ ) {
        ( $methods, $pattern ) = ( $1, $2 );
    }
    elsif ( $dlines[$i] =~ /\A(get|post|put|delete|patch|options) ('[^']*'|qr\{.*\}) => sub \{/ ) {
        ( $methods, $pattern ) = ( $1, $2 );
    }
    else { next }
    my $handler = '';
    for my $j ( $i + 1 .. $#dlines ) {
        last if $dlines[$j] =~ /\A\};/;
        if ( $dlines[$j] =~ /_run_(?:backend|authorized)\('(\w+)'\)/ ) { $handler = $1; last }
    }
    die "no backend handler found for Dancer route $methods $pattern\n" if $handler eq '';
    push @declarations, { methods => $methods, pattern => $pattern, handler => $handler };
}

# --- The dispatch branches, in source order.
my $app = code_of( slurp("$tree/lib/Developer/Dashboard/Web/App.pm") );
$app =~ /^sub dispatch_request \{(.*?)^\}/ms or die "dispatch_request not found\n";
my $dispatch = $1;
my ( @branches, @guards );
my $pending = '';
for my $line ( split /\n/, $dispatch ) {
    if ( $line =~ /_invalid_saved_page_id_response/ ) {
        push @guards, 'invalid app id, judged on the whole /app tail before any branch';
        next;
    }
    if ( $line =~ /\A\s*if \( my \$custom_route = \$self->(_custom_skill_route_response)\b/ ) {
        push @branches, { condition => 'no branch above matched', handler => $1 };
        $pending = '';
        next;
    }
    if ( $line =~ /\A\s*return \$self->(\w+)\(.*\) if (.+);\z/ ) {
        push @branches, { condition => $2, handler => $1 };
        $pending = '';
        next;
    }
    if ( $line =~ /\A\s*if \( (.+) \) \{\z/ ) { $pending = $1; next }
    if ( $line =~ /\A\s*return \$self->(\w+)\(/ ) {
        push @branches,
          { condition => ( $pending ne '' ? $pending : '(unconditional)' ), handler => $1 };
        $pending = '';
        next;
    }
    if ( $line =~ /\A\s*return \[ 404,/ ) {
        push @branches, { condition => 'nothing above matched', handler => 'plain 404' };
        $pending = '';
        next;
    }
    $pending = '' if $line =~ /\A\s*\}\z/;
}

# --- The entries: pre-dispatch direct handlers, then the branches.
my %dispatched = map { $_->{handler} => 1 } @branches;
my @pre = grep { $_->{handler} ne 'dispatch_request' && !$dispatched{ $_->{handler} } }
  @declarations;
my @entries = (
    ( map { +{ where => 'Dancer, pre-dispatch', condition => "$_->{methods} $_->{pattern}",
               handler => $_->{handler} } } @pre ),
    ( map { +{ where => 'dispatch_request', condition => $_->{condition},
               handler => $_->{handler} } } @branches ),
);

print "- Dancer declarations: ", scalar @declarations, "\n";
print "- Pre-dispatch entries (direct handler dispatch never calls): ",
  scalar @pre, " (", join( ', ', map $_->{handler}, @pre ), ")\n";
print "- dispatch_request branches: ", scalar @branches, "\n";
print "- Guards, not entries: ", join( '; ', @guards ) || 'none', "\n";
print "- Route-table entries: ", scalar @pre, " + ", scalar @branches,
  " = ", scalar @entries, "\n";
print "\n| # | Dancer declaration | Backend handler |\n| --- | --- | --- |\n";
my $n = 0;
print "| ", ++$n, " | `", cell("$_->{methods} $_->{pattern}"), "` | `$_->{handler}` |\n"
  for @declarations;
print "\n| # | Entry source | Condition as written | Handler |\n",
  "| --- | --- | --- | --- |\n";
$n = 0;
print "| ", ++$n, " | $_->{where} | `", cell( $_->{condition} ), "` | `$_->{handler}` |\n"
  for @entries;

# --- Reconciliation with the published list.
my $doc = "$tree/docs/coverage/routes-features.md";
if ( !-f $doc ) { print "\n- Reconciliation: $doc not in this tree, nothing checked\n"; exit 0 }
my $text = slurp($doc);
$text =~ /^## HTTP: .*?\n(.*?)(?=^## |\z)/ms or die "no HTTP section in $doc\n";
my $section = $1;
my %row;
$row{$1} = $2 while $section =~ /^\| (\d+) \|(.*)$/gm;
my @problems;
push @problems, "published rows " . scalar( keys %row ) . ", derived entries " . scalar @entries
  if keys %row != @entries;
for my $i ( 0 .. $#entries ) {
    my $want = $entries[$i]{handler};
    push @problems, "row " . ( $i + 1 ) . " missing" and next if !exists $row{ $i + 1 };
    push @problems, "row " . ( $i + 1 ) . " does not name derived handler $want"
      if index( $row{ $i + 1 }, $want ) < 0;
}
die "\nReconciliation FAILED:\n- " . join( "\n- ", @problems ) . "\n" if @problems;
print "\n- Reconciliation: routes-features.md carries exactly these ",
  scalar @entries, " entries, in this order, each row naming its handler\n";
