#!/usr/bin/perl
# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# b64.pl — base64 encode/decode WITHOUT MIME::Base64 (recoveryOS perl 5.34 is minimal, no module).
#   enc <hexstring>  -> base64 (single line) to STDOUT
#   dec              -> raw bytes to STDOUT (base64 from STDIN; ignores non-base64 chars and '=')
use strict; use warnings;
my @E=('A'..'Z','a'..'z','0'..'9','+','/');
my %D; @D{@E}=0..63;
my $mode=shift || '';
if($mode eq 'enc'){
  my $hex=shift||''; $hex=~s/\s//g;
  my $d=pack("H*",$hex);
  my $r="";
  for(my $i=0;$i<length($d);$i+=3){
    my $c=substr($d,$i,3); my $n=length($c); $c.=("\0" x (3-$n));
    my $v=(ord(substr($c,0,1))<<16)|(ord(substr($c,1,1))<<8)|ord(substr($c,2,1));
    my $s=$E[($v>>18)&63].$E[($v>>12)&63].$E[($v>>6)&63].$E[$v&63];
    if($n==1){ substr($s,2,2)="=="; } elsif($n==2){ substr($s,3,1)="="; }
    $r.=$s;
  }
  print $r;
} elsif($mode eq 'dec'){
  local $/; my $s=<STDIN>; $s = defined($s)?$s:""; $s=~s/[^A-Za-z0-9+\/]//g;   # drop '=' too -> the tail length gives the byte count
  binmode STDOUT;
  for(my $i=0;$i<length($s);$i+=4){
    my $q=substr($s,$i,4); my $n=length($q); last if $n<2;
    my $v=0; for my $k (0..$n-1){ $v=($v<<6)|$D{substr($q,$k,1)}; }
    $v <<= 6*(4-$n);
    my @b=(($v>>16)&255,($v>>8)&255,$v&255);
    print chr($b[$_]) for 0..($n-2);
  }
} else { die "usage: b64.pl enc <hex> | dec (base64 on stdin)\n"; }
