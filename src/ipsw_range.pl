#!/usr/bin/perl
# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# ipsw_range.pl — partial fetch of files from an IPSW (zip) over HTTP Range, via curl (no python3/LWP).
#   ZIP64-aware. For recovery/stock: only perl + curl are needed. inflate (method=8) uses
#   Compress::Raw::Zlib when the module is present; for STORED (method=0) no module is needed.
# Usage: ipsw_range.pl <ipsw_url> <outdir> <regex>   (regex over the full path inside the zip, e.g. 'Firmware/DP855/X1768/')
use strict; use warnings;
my $LIST=0; if (@ARGV && $ARGV[0] eq '--list'){ $LIST=1; shift @ARGV; }  # --list: print matches (name\tmethod\tcomp\tuncomp), no download
my ($URL,$OUT,$RX);
if ($LIST){ ($URL,$RX)=@ARGV; } else { ($URL,$OUT,$RX)=@ARGV; }
die "usage: ipsw_range.pl [--list] <url> [outdir] <regex>\n" unless $URL && defined $RX && ($LIST || $OUT);
mkdir $OUT unless $LIST || -d $OUT;
my $rx = qr/$RX/;

sub rng { my ($s,$e)=@_;
  my $want = $e-$s+1; die "bad range $s-$e\n" if $want <= 0;
  # rev6#1: timeouts so a stalled network cannot hang prep forever (there is no cancel on the prep screen).
  # rev7#2: retry in PERL, NOT via curl --retry: curl writes to a pipe, so a retried transfer is appended
  # to what was already sent and DUPLICATES bytes. A fresh curl each try + an exact-length check avoids it.
  my $why = "";
  for my $try (1..4) {
    open(my $f,"-|","curl","-sf","--connect-timeout","20","--speed-limit","1024","--speed-time","30","-r","$s-$e",$URL)
      or die "curl fork: $!";
    binmode $f; my $d = do { local $/; <$f> }; close $f; my $st = $?;
    return $d if $st == 0 && defined $d && length($d) == $want;
    $why = sprintf("curl status %d, %d of %d bytes", $st >> 8, defined $d ? length($d) : 0, $want);
    sleep(2*$try) if $try < 4;
  }
  die "range $s-$e failed after 4 attempts ($why)\n"; }

# total size
my $tot; open(my $c,"-|","curl","-sfI","--connect-timeout","20","--max-time","60","-r","0-0",$URL) or die "curl head: $!";
while(<$c>){ $tot=$1 if /Content-Range:\s*bytes\s+\d+-\d+\/(\d+)/i; } close $c;
die "could not get IPSW size\n" unless $tot;
printf STDERR "IPSW: %d bytes (%.1f GB)\n", $tot, $tot/1e9;

# EOCD / ZIP64
my $tail = rng($tot>65557?$tot-65557:0, $tot-1);
my $i = rindex($tail, "PK\x05\x06"); die "no EOCD\n" if $i<0;
my ($cd_size,$cd_off,$nent);
$cd_size = unpack("V", substr($tail,$i+12,4));
$cd_off  = unpack("V", substr($tail,$i+16,4));
$nent    = unpack("v", substr($tail,$i+10,2));
if ($cd_off==0xFFFFFFFF || $cd_size==0xFFFFFFFF || $nent==0xFFFF){
  my $j = rindex($tail,"PK\x06\x07"); die "no ZIP64 locator\n" if $j<0;
  my $z64 = unpack("Q<", substr($tail,$j+8,8));
  my $z = rng($z64,$z64+56);
  die "no ZIP64 EOCD\n" unless substr($z,0,4) eq "PK\x06\x06";
  $nent    = unpack("Q<", substr($z,32,8));
  $cd_size = unpack("Q<", substr($z,40,8));
  $cd_off  = unpack("Q<", substr($z,48,8));
  printf STDERR "ZIP64: entries=%d cd_off=%d cd_size=%d\n",$nent,$cd_off,$cd_size;
}
my $cd = rng($cd_off,$cd_off+$cd_size-1);

# parse the central directory
my $p=0; my @hits;
while ($p+46 <= length($cd) && substr($cd,$p,4) eq "PK\x01\x02"){
  my $method = unpack("v", substr($cd,$p+10,2));
  my $crc    = unpack("V", substr($cd,$p+16,4));
  my $comp   = unpack("V", substr($cd,$p+20,4));
  my $uncomp = unpack("V", substr($cd,$p+24,4));
  my $nlen   = unpack("v", substr($cd,$p+28,2));
  my $elen   = unpack("v", substr($cd,$p+30,2));
  my $clen   = unpack("v", substr($cd,$p+32,2));
  my $lho    = unpack("V", substr($cd,$p+42,4));
  my $name   = substr($cd,$p+46,$nlen);
  my $extra  = substr($cd,$p+46+$nlen,$elen);
  my ($comp64,$uncomp64,$lho64)=($comp,$uncomp,$lho);
  my $ep=0;
  while ($ep+4 <= length($extra)){
    my ($tag,$sz)=unpack("vv",substr($extra,$ep,4));
    if ($tag==0x0001){ my $v=substr($extra,$ep+4,$sz); my $vp=0;
      if($uncomp==0xFFFFFFFF){ $uncomp64=unpack("Q<",substr($v,$vp,8)); $vp+=8; }
      if($comp  ==0xFFFFFFFF){ $comp64  =unpack("Q<",substr($v,$vp,8)); $vp+=8; }
      if($lho   ==0xFFFFFFFF){ $lho64   =unpack("Q<",substr($v,$vp,8)); $vp+=8; }
    }
    $ep += 4+$sz;
  }
  push @hits,[$name,$method,$comp64,$uncomp64,$lho64,$crc] if $name =~ $rx && $name !~ m{/$};  # skip directories
  $p += 46+$nlen+$elen+$clen;
}
printf STDERR "matched entries: %d\n", scalar(@hits);

my $have_zlib = eval { require Compress::Raw::Zlib; 1 } ? 1 : 0;

# raw-deflate -> inflated: via Compress::Raw::Zlib (normal macOS), else mini-zip + ditto/bsdtar (recovery)
sub inflate_raw {
  my ($data,$crc,$comp,$uncomp)=@_;
  if ($have_zlib){
    my ($inf)=Compress::Raw::Zlib::Inflate->new(-WindowBits=>-15);
    die "inflate init\n" unless $inf;
    my $out=""; $inf->inflate($data,$out); return $out;
  }
  my $nm="payload";
  my $lfh="PK\x03\x04".pack("v5 V3 v2", 20,0,8,0,0, $crc,$comp,$uncomp, length($nm),0).$nm;
  my $zip=$lfh.$data; my $cdoff=length($zip);
  my $cdh="PK\x01\x02".pack("v6 V3 v5 V2", 20,20,0,8,0,0, $crc,$comp,$uncomp, length($nm),0,0,0,0, 0,0).$nm;
  $zip.=$cdh; my $cdsz=length($cdh);
  $zip.="PK\x05\x06".pack("v4 V2 v", 0,0,1,1, $cdsz,$cdoff, 0);
  my $tz="$OUT/.mz.$$.zip"; my $td="$OUT/.mz.$$.d"; mkdir $td unless -d $td;
  open(my $z,">",$tz) or die "mz: $!"; binmode $z; print $z $zip; close $z;
  (system("ditto","-x","-k",$tz,$td)==0) or (system("bsdtar","-x","-f",$tz,"-C",$td)==0) or die "ditto/bsdtar failed to unpack the mini-zip\n";
  open(my $r,"<","$td/$nm") or die "$td/$nm missing after unpack\n"; binmode $r; local $/; my $out=<$r>; close $r;
  unlink $tz; system("rm","-rf",$td);
  return $out;
}

for my $h (@hits){
  my ($name,$method,$comp,$uncomp,$lho,$crc)=@$h;
  if ($LIST){ printf "%s\t%d\t%d\t%d\n",$name,$method,$comp,$uncomp; next; }   # listing: STDOUT, no download
  printf STDERR "  %-48s method=%d comp=%d uncomp=%d\n", $name,$method,$comp,$uncomp;
  my $lh = rng($lho,$lho+29);
  die "bad local header for $name\n" unless substr($lh,0,4) eq "PK\x03\x04";
  my $nlen=unpack("v",substr($lh,26,2)); my $elen=unpack("v",substr($lh,28,2));
  my $doff=$lho+30+$nlen+$elen;
  my $data=rng($doff,$doff+$comp-1);
  if ($method==8){ $data=inflate_raw($data,$crc,$comp,$uncomp); }
  elsif ($method!=0){ die "compression method $method not supported\n"; }
  (my $base=$name)=~s#.*/##;
  open(my $o,">","$OUT/$base") or die "write $base: $!"; binmode $o; print $o $data; close $o;
  printf STDERR "  SAVED %-40s %d bytes\n", $base, length($data);
}
