package inc::DynamicConfig;

# Local Dist::Zilla MetaProvider (issue 726). Runtime prereqs are
# OS-conditional: Win32::API and Win32API::File are declared
# MSWin32-only in Makefile.PL and cpanfile and cannot stand
# unconditional in META, so the shipped META prereq list is not
# complete as-is and an installer must run configure. Core
# Dist::Zilla hard-codes the flag to 0 in _build_distmeta and has
# no attribute for it, so only a MetaProvider can say otherwise;
# CPAN::Meta::Merge ORs the boolean, so this claim survives the
# later merge of the hard-coded 0. The built META read-back in
# t/1259 is the cell that proves it, never this text alone.
#
# Loaded from dist.ini as [=inc::DynamicConfig]: the equals stops
# Dist::Zilla prepending Dist::Zilla::Plugin::, and the inc::
# package matches this file because Config::MVP::Reader puts the
# current working directory, never inc/, on @INC. Dist::Zilla
# must therefore be run from the dist root. Moose and the
# MetaProvider role are already present wherever Dist::Zilla runs,
# so this adds no release or runtime dependency. It ships in the
# tarball unexcluded, so the tarball stays rebuildable; PAUSE does
# not index inc/, and AutoPrereqs, PkgVersion and
# MetaProvides::Package none of them scan it.

use Moose;

with 'Dist::Zilla::Role::MetaProvider';

sub metadata { return { dynamic_config => 1 } }

__PACKAGE__->meta->make_immutable;

1;
