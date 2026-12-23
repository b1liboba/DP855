#!/usr/bin/perl
# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# ipsw_catalog.pl — extract the Restore FirmwareURL for a Mac model from Apple's macOS IPSW catalog
# (mesu com_apple_macOSIPSW.xml, a plist). Core-only perl (works in recoveryOS; no XML modules).
#
# The build-version key under each model is NOT known in advance, and the "Unknown" key is present
# for most but not all models — so we iterate the keys directly under the model and take the one
# whose dict contains Restore -> FirmwareURL. If several qualify, the highest ProductVersion wins.
#
# Usage: ipsw_catalog.pl <catalog.xml> <model>   -> prints FirmwareURL to STDOUT (exit 0); exit 1 if absent.
use strict; use warnings;

my ($file, $model) = @ARGV;
die "usage: ipsw_catalog.pl <catalog.xml> <model>\n" unless defined $file && defined $model;
open my $fh, '<', $file or die "open $file: $!\n";
local $/; my $xml = <$fh>; close $fh;

# balanced_dict(S, i): i points at a "<dict>"; return (inner_text, index_after_matching </dict>) or ().
sub balanced_dict {
  my ($s, $i) = @_;
  return () unless substr($s, $i, 6) eq "<dict>";
  my $len = length($s); my $depth = 1; my $p = $i + 6; my $start = $p;
  while ($p < $len) {
    my $od = index($s, "<dict>",  $p);
    my $cd = index($s, "</dict>", $p);
    return () if $cd < 0;
    if ($od >= 0 && $od < $cd) { $depth++; $p = $od + 6; }
    else { $depth--; return (substr($s, $start, $cd - $start), $cd + 7) if $depth == 0; $p = $cd + 7; }
  }
  return ();
}

# iter_dict(S): list of [keyname, inner_dict_text] for every top-level key whose value is a <dict>.
# Scalar values (<string>/<true/>/<integer>/<array>...) are stepped over, not recursed into.
sub iter_dict {
  my ($s) = @_; my @out; my $p = 0; my $len = length($s);
  while ($p < $len) {
    my $ks = index($s, "<key>", $p);  last if $ks < 0;
    my $ke = index($s, "</key>", $ks); last if $ke < 0;
    my $name = substr($s, $ks + 5, $ke - ($ks + 5));
    my $lt = index($s, "<", $ke + 6); last if $lt < 0;
    if (substr($s, $lt, 6) eq "<dict>") {
      my ($inner, $after) = balanced_dict($s, $lt); last unless defined $inner;
      push @out, [$name, $inner]; $p = $after;
    } else {
      my $gt = index($s, ">", $lt); last if $gt < 0;
      if (substr($s, $gt - 1, 1) eq "/") { $p = $gt + 1; }          # self-closing <true/>
      else { my $tag = substr($s, $lt + 1, $gt - $lt - 1); $tag =~ s/\s.*//s;
             my $ce = index($s, "</$tag>", $gt); last if $ce < 0; $p = $ce + length("</$tag>"); }
    }
  }
  return @out;
}

# keyed_dict(S, name): inner text of the first top-level key named <name> whose value is a dict.
sub keyed_dict { my ($s, $n) = @_; for my $kv (iter_dict($s)) { return $kv->[1] if $kv->[0] eq $n; } return undef; }

# vercmp(a,b): dotted numeric compare -> -1/0/1 (non-digits in a field are ignored).
sub vercmp {
  my ($a, $b) = @_; my @a = split /\./, $a; my @b = split /\./, $b;
  my $n = @a > @b ? @a : @b;
  for (my $i = 0; $i < $n; $i++) {
    my $x = defined $a[$i] ? $a[$i] : 0; my $y = defined $b[$i] ? $b[$i] : 0;
    $x =~ s/\D.*//s; $y =~ s/\D.*//s; $x = 0 if $x eq ''; $y = 0 if $y eq '';
    return $x <=> $y if $x != $y;
  }
  return 0;
}

# navigate: MobileDeviceSoftwareVersionsByVersion -> "1" -> MobileDeviceSoftwareVersions -> <model>
my $bv  = keyed_dict($xml, "MobileDeviceSoftwareVersionsByVersion"); exit 1 unless defined $bv;
my $v1  = keyed_dict($bv,  "1");                                     exit 1 unless defined $v1;
my $msv = keyed_dict($v1,  "MobileDeviceSoftwareVersions");          exit 1 unless defined $msv;
my $md  = keyed_dict($msv, $model);                                  exit 1 unless defined $md;

# iterate build keys under the model; keep those with Restore -> FirmwareURL, pick highest ProductVersion
my @cand;
for my $kv (iter_dict($md)) {
  my $rd = keyed_dict($kv->[1], "Restore"); next unless defined $rd;
  my ($url) = $rd =~ m{<key>FirmwareURL</key>\s*<string>([^<]+)</string>}; next unless $url;
  my ($pv)  = $rd =~ m{<key>ProductVersion</key>\s*<string>([^<]+)</string>};
  push @cand, [defined $pv ? $pv : "0", $url];
}
exit 1 unless @cand;
@cand = sort { vercmp($b->[0], $a->[0]) } @cand;
print $cand[0][1];
exit 0;
