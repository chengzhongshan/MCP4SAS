#!/usr/bin/env perl
# Make small, sample-keyed GTEx V8 TPM caches for Boxplots4GenesInGTExV8.sas.
# Run with Cygwin Perl, macOS Perl or Linux Perl. No R or Python data processing.
use strict;
use warnings;
use Compress::Zlib qw(uncompress);
use IO::Compress::Gzip qw($GzipError);
use JSON::PP qw(decode_json);
use Getopt::Long qw(GetOptionsFromArray);
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use Fcntl qw(O_WRONLY O_CREAT O_EXCL);
use File::Copy qw(copy);
use Cwd qw(abs_path);
use Digest::SHA qw(sha256_hex);

sub validate_range {
    my ($headers,$range,$limit,$received)=@_;
    # A proxy or redirect may add earlier header blocks. Only the last counts.
    my ($response)=(split /\r?\n\r?\n/,$headers)[-1];
    die "UCSC did not return the exact requested byte range $range\n"
        unless defined($response) && $response =~ /\AHTTP\/[\d.]+\s+206\b/i
            && $response =~ /^Content-Range:\s*bytes \Q$range\E\/\d+\s*$/im
            && $received==$limit;
}

sub fetch {
    my ($tmp,$url,$limit,$range)=@_;
    my @args=('curl','--disable','--fail','--silent','--show-error','--location',
        '--proto','=https','--proto-redir','=https','--connect-timeout','20',
        '--max-time','100','--retry','2','--max-filesize',$limit,
        '--output',"$tmp/body",'--dump-header',"$tmp/response");
    push @args,('--range',$range) if defined $range;
    system(@args,$url)==0 or die "Could not fetch $url\n";
    die "Oversized response from $url\n" if -s "$tmp/body" > $limit;
    open my $f,'<:raw',"$tmp/body" or die $!;
    local $/;
    my $body=<$f>;
    die "Empty or oversized response from $url\n" unless length($body) && length($body)<=$limit;
    if (defined $range) {
        open my $h,'<:raw',"$tmp/response" or die $!;
        validate_range(scalar(<$h>),$range,$limit,length($body));
    }
    return $body;
}

sub tissue_key {my $s=lc shift; $s=~s/[^a-z0-9]//g; return $s}

sub check_portal {
    my ($tmp,$symbol,$id,$samples,$values)=@_;
    my $api=decode_json(fetch($tmp,"https://gtexportal.org/api/v2/expression/geneExpression?gencodeId=$id&datasetId=gtex_v8",4_000_000));
    my (%portal,%observed);
    for my $t (@{$api->{data}}) {
        die "Unexpected Portal identity for $symbol\n" unless $t->{datasetId} eq 'gtex_v8' && $t->{unit} eq 'TPM' &&
          uc($t->{geneSymbol}) eq $symbol && $t->{gencodeId} eq $id;
        my $key=tissue_key($t->{tissueSiteDetailId});
        die "Unexpected Portal data\n" unless ref $t->{data} eq 'ARRAY';
        die "Invalid Portal observation for $symbol\n" if grep {
            !defined || !/\A\d+(?:\.\d+)?(?:[eE][+-]?\d+)?\z/ || $_>1_000_000
        } @{$t->{data}};
        push @{$portal{$key}},@{$t->{data}};
    }
    # Portal arrays do not identify samples. Compare sorted values by tissue
    # including zeros and ties. Allow rounding to five decimal places and
    # Float32 storage. Keep the UCSC order and expression precision unchanged.
    for my $i (0..$#$samples) {
        my $key=tissue_key($samples->[$i][2]);
        push @{$observed{$key}},$values->[$i];
    }
    my $maxerr=0;
    die "Tissue set mismatch\n" unless keys(%observed)==keys(%portal);
    for my $key (sort keys %observed) {
        my @x=sort {$a<=>$b} @{$observed{$key}};
        my @y=sort {$a<=>$b} @{$portal{$key}||[]};
        die "Count mismatch: $symbol $key ".@x." vs ".@y."\n" unless @x==@y;
        for my $j (0..$#x) {
            my $d=abs($x[$j]-$y[$j]);
            die "Portal mismatch for $symbol, $key at $j: $x[$j] vs $y[$j]\n"
               if $d>0.00000501+abs($y[$j])*0.00000006;
            $maxerr=$d if $d>$maxerr;
        }
    }
    printf "%s: verified %d tissue distributions against the GTEx Portal, max abs TPM difference %.8g.\n",$symbol,scalar(keys %portal),$maxerr;
}

sub upload {
    my ($repo,$oda,$out,$tmp,$wanted,$files)=@_;
    my ($home)=$oda=~m{^(/home/[^/]+)};
    my $tag='gt8_'.substr(sha256_hex($tmp.time.$$),0,16);
    my $runner="$repo/run_sas_codes_or_files_in_ODA.pl";
    my @run=($^X,$runner,'--saspy-cfgname','oda','--oda-macro-loading','none','--run-timeout-seconds',240);
    local $ENV{OPEN_RESULT}=0;
    local $ENV{SAS_ODA_AUTOLOAD_MACROS}=0;
    my (@up,@remove);
    my $install="options nosource;\n%macro g8install;\n%local n ids bad;\n";
    my $publish='';
    for my $i (0..$#$files) {
        my $file=$files->[$i];
        my $stage=$tag.'_'.$i.'.tsv.gz';
        copy("$out/$file","$tmp/$stage") or die $!;
        push @up,('--upload-file',"$tmp/$stage");
        push @remove,('--delete-file',"$home/$stage");
        my $size=-s "$tmp/$stage";
        my $symbol=$wanted->[$i];
        $install.=qq{
%if %sysfunc(fileexist(%str($oda/$file))) %then %do;
  %put ERROR: GTEX_V8 cache already exists for $symbol. No files replaced.;
  %return;
%end;
filename gtfile zip "$home/$stage" gzip;
data work._gtcheck;
  length gene \$48 seq_id \$64;
  infile gtfile dlm='09'x dsd firstobs=2 truncover lrecl=1024;
  input gene :\$48. seq_id :\$64. tpm :best32.;
  bad=(gene ne "$symbol" or missing(seq_id) or missing(tpm) or tpm<0);
run;
filename gtfile clear;
proc sql noprint;
  select count(*), count(distinct seq_id), sum(bad) into :n trimmed,:ids trimmed,:bad trimmed from work._gtcheck;
quit;
%if &n ne 17382 or &ids ne 17382 or &bad ne 0 %then %do;
  %put ERROR: GTEX_V8 Invalid $symbol TSV.;
  %return;
%end;
};
        $publish.=qq{
filename gtfrom "$home/$stage" recfm=n;
filename gtto "$oda/$file" recfm=n;
data _null_;
  if fexist('gtto') then rc=1;
  else rc=fcopy('gtfrom','gtto');
  if rc ne 0 then do; msg=sysmsg();put 'ERROR: GTEX_V8 Cannot copy $file ' msg;end;
  else do;
    f=fopen('gtto','I',1,'B');
    if f>0 then do; bytes=input(finfo(f,'File Size (bytes)'),best32.); rc=fclose(f); end;
    if bytes=$size then do;
      rc=fdelete('gtfrom');
      if rc ne 0 then put 'ERROR: GTEX_V8 Cannot remove temporary file $stage';
      else put 'GTEX_INSTALLED $file $size';
    end;
    else do;
      rc=fdelete('gtto');
      put 'ERROR: GTEX_V8 Incomplete copy $file';
    end;
  end;
run;
filename gtfrom clear;
filename gtto clear;
};
    }
    open my $program,'>:raw',"$out/$tag.sas" or die $!;
    print {$program} $install,$publish,"%mend;\n%g8install;\n";
    close $program or die $!;
    my $failed=system(@run,'--output-prefix',"$out/$tag-upload",@up);
    $failed=system(@run,'--output-prefix',"$out/$tag-install",'--file',"$out/$tag.sas") unless $failed;
    my $log='';
    if (open my $fh,'<',"$out/$tag-install/output.html.info.txt") {local $/; $log=<$fh>;close $fh}
    if ($failed || $log=~/^ERROR/m || grep { $log !~ /^GTEX_INSTALLED \Q$_\E /m } @$files) {
        # These are unique upload names created by this invocation.
        system(@run,'--output-prefix',"$out/$tag-cleanup",@remove);
        die "Check MCP4SAS logs in $out for an incomplete upload.\n";
    }
    print "Verified ".scalar(@$files)." GTEx gene files in $oda.\n";
}

sub main {
    my ($genes,$out,$repo,$oda,$check,$help);
    GetOptionsFromArray(\@_,'genes=s'=>\$genes,'out=s'=>\$out,'mcp4sas=s'=>\$repo,'oda-dir=s'=>\$oda,
               'check-portal!'=>\$check,'help'=>\$help) or die "Invalid arguments\n";
    my $usage=<<'HELP';
perl tools/prepare_gtex_v8.pl --genes "MAP3K19 CXCR4" --out new_folder [--check-portal]
   [--mcp4sas /path/to/MCP4SAS --oda-dir /home/your.name/data/GTEx_V8]
Without the final two options, upload the generated .tsv.gz files unchanged
to the directory assigned to the GTEx libref. Existing caches are never replaced.
HELP
    if ($help) {print $usage; return}
    die $usage unless !@_ && $genes && $out && (!!$repo == !!$oda);
    my @wanted=grep {length} split /[\s,]+/,uc($genes);
    my %seen;
    die "Use unique gene symbols (letters, digits, underscore, hyphen or dot).\n"
      if !@wanted || grep { !/\A[A-Z0-9][A-Z0-9_.-]{0,47}\z/ || $seen{$_}++ } @wanted;
    if ($repo) {
        $repo=abs_path($repo);
        die "Check --mcp4sas and --oda-dir.\n" unless $repo && -f "$repo/run_sas_codes_or_files_in_ODA.pl"
           && $oda =~ m{\A/home/[a-zA-Z0-9_.-]+(?:/[a-zA-Z0-9_. -]+)+\z} && $oda !~ m{/\.\.?(?:/|\z)};
    }
    make_path($out) unless -d $out;
    $out=abs_path($out) or die "Cannot resolve output folder\n";
    my @files=map {"gtex8_$_.tsv.gz"} @wanted;
    for (@files) {die "Cache already exists in output directory: $_\n" if -e "$out/$_" || -l "$out/$_"}
    my $tmp=tempdir('gt8_XXXXXXXX',DIR=>$out,CLEANUP=>1);
    my $url='https://cells.ucsc.edu/gtex8';

    my $ds=decode_json(fetch($tmp,"$url/dataset.json",5_000_000));
    die "Unexpected UCSC release, units, encoding or sample count\n"
        unless $ds->{name} eq 'gtex8' && $ds->{matrixArrType} eq 'Float32' && $ds->{unit} eq 'TPM' && $ds->{sampleCount}==17382;
    my $idx=decode_json(fetch($tmp,"$url/exprMatrix.json",6_000_000));
    my %lookup;
    for my $k (keys %$idx) {push @{$lookup{uc $k}},$k}
    for (@wanted) {die "Missing or ambiguous UCSC gene: $_\n" unless $lookup{$_} && @{$lookup{$_}}==1}
    my @lines=split /\r?\n/,fetch($tmp,"$url/meta.tsv",20_000_000);
    my @headers=split /\t/,shift(@lines),-1;
    my %fields=map { (split /\|/,$headers[$_])[-1] => $_ } 0..$#headers;
    for (qw(SAMPID SMTS SMTSD SEX)) {die "Missing field $_\n" unless exists $fields{$_}}
    my (@samples,%ids);
    for my $line (@lines) {
        my @cols=split /\t/,$line,-1;
        my @s=@cols[@fields{qw(SAMPID SMTS SMTSD SEX)}];
        die "Invalid sample metadata at index ".(1+@samples)."\n" unless
          @cols==@headers && $s[0]=~/\AGTEX-[\w-]+\z/ && !$ids{$s[0]}++ && $s[1] && $s[2] && $s[3]=~/\A[MF]\z/;
        push @samples,\@s;
    }
    die "Sample count mismatch\n" unless @samples==$ds->{sampleCount};
    my $bytes=0;
    for my $n (0..$#wanted) {
        my $symbol=$wanted[$n];
        my ($offset,$length)=@{$idx->{$lookup{$symbol}[0]}};
        die "Invalid byte range for $symbol\n" unless $offset=~/^\d+$/ && $length=~/^\d+$/ && $length>0 && $length<150000;
        my $data=uncompress(fetch($tmp,"$url/exprMatrix.bin",$length,$offset.'-'.($offset+$length-1)));
        $bytes+=$length;
        die "Invalid zlib stream for $symbol\n" unless defined $data;
        die "Truncated row for $symbol\n" unless length($data)>=2;
        my $idlen=unpack('v',$data);
        die "Invalid expression row length\n" unless length($data)==2+$idlen+4*@samples;
        my $id=substr($data,2,$idlen);
        die "Unexpected Ensembl ID for $symbol\n" unless $id=~/\AENSG\d+\.\d+\z/;
        my @exp=unpack('f<*',substr($data,2+$idlen));
        die "Invalid TPM in $symbol\n" if grep {!($_>=0 && $_<=1_000_000)} @exp;
        if ($check) {check_portal($tmp,$symbol,$id,\@samples,\@exp)}
        @exp=map {my $s=sprintf('%.4g',$_); pack('f<',$s) eq pack('f<',$_) ? $s : sprintf('%.9g',$_)} @exp;
        my $name=$files[$n];
        my $z=IO::Compress::Gzip->new("$tmp/$name",Time=>0,Name=>'') or die "gzip: $GzipError\n";
        print {$z} "gene\tseq_id\ttpm\tTissue\tcluster\tsex\txi\n";
        for my $i (0..$#samples) {
            my ($sample,$tissue,$cluster,$sex)=@{$samples[$i]};
            print {$z} join("\t",$symbol,$sample,$exp[$i],$tissue,$cluster,$sex,$i+1),"\n" or die $GzipError;
        }
        $z->close or die $GzipError;
        print "$symbol $id: $length compressed expression bytes, ".scalar(@samples)." samples, $name ".(-s "$tmp/$name")." bytes.\n";
    }
    # Create each file exclusively even if another run started after our first check.
    for my $name (@files) {
        my $dest="$out/$name";
        sysopen my $fh,$dest,O_WRONLY|O_CREAT|O_EXCL or die "Cannot create $dest: $!\n";
        binmode $fh;
        unless (copy("$tmp/$name",$fh) && close $fh) {
            my $reason=$!;
            close $fh if defined fileno $fh;
            unlink $dest;
            die "Cannot write $dest: $reason\n";
        }
    }
    print "Fetched $bytes indexed expression bytes. No full matrix requested.\n";
    upload($repo,$oda,$out,$tmp,\@wanted,\@files) if $repo;
}

main(@ARGV) unless caller;
1;
