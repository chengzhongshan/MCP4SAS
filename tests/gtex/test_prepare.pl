#!/usr/bin/env perl
# Offline. Generate the full V8 sample count in memory, with invented IDs.
use strict;
use warnings;
use FindBin qw($Bin);
use File::Temp qw(tempdir);
use Test::More;
use Compress::Zlib qw(compress);
use IO::Uncompress::Gunzip qw(gunzip $GunzipError);
use JSON::PP qw(encode_json);
require "$Bin/../../tools/prepare_gtex_v8.pl";

my $partial="HTTP/2 206\r\nContent-Range: bytes 100-102/999\r\n\r\n";
ok(eval {validate_range("HTTP/1.1 302 Found\r\n\r\n$partial",'100-102',3,3); 1},
   'accept the final partial response after a redirect');
for my $case (
    ['200 instead of 206', "HTTP/2 200\r\nContent-Length: 3\r\n\r\n",3],
    ['earlier response only', $partial."HTTP/2 200\r\n\r\n",3],
    ['different offset', "HTTP/2 206\r\nContent-Range: bytes 103-105/999\r\n\r\n",3],
    ['short body', $partial,2]) {
    eval { validate_range($case->[1],'100-102',3,$case->[2]) };
    like($@,qr/exact requested byte range/,"reject $case->[0]");
}

my $dir=tempdir(CLEANUP=>1);
my $id='ENSG000001.1';
my @values=map { $_ % 2 ? 0 : 2.5 } 1..17382;
my $row=compress(pack('v',length($id)).$id.pack('f<*',@values));
my $metadata="SAMPID\tSMTS\tSMTSD\tSEX\n".
    join('',map {"GTEX-T$_\tOrgan\tTissue A\t".($_%2 ? 'M' : 'F')."\n"} 1..17382);
my (@ranges,$mode);
sub fixture {
    my ($tmp,$url,$limit,$range)=@_;
    return encode_json({name=>'gtex8',unit=>'TPM',matrixArrType=>'Float32',sampleCount=>17382})
        if $url=~m{/dataset\.json$};
    return encode_json({DEMO=>[100,length $row], BAD=>[900,length $row]})
        if $url=~m{/exprMatrix\.json$};
    if ($url=~m{/meta\.tsv$}) {
        my $data=$metadata;
        $data=~s/GTEX-T2\t/GTEX-T1\t/ if $mode eq 'duplicate';
        return $data;
    }
    if ($url=~m{/exprMatrix\.bin$}) {
        push @ranges,[$range,$limit];
        return $range=~/^900-/ ? 'corrupt' : $row;
    }
    if ($url=~m{gtexportal\.org/api/}) {
        my @portal=reverse @values;
        $portal[0]=123 if $mode eq 'mismatch';
        return encode_json({data=>[{datasetId=>'gtex_v8',unit=>'TPM',geneSymbol=>'DEMO',
                gencodeId=>$id,tissueSiteDetailId=>'Tissue_A',data=>\@portal}]});
    }
    die "Unexpected request $url";
}
sub prepare {
    my ($case,$genes)=@_;
    $mode=$case;
    no warnings qw(once redefine);
    local *main::fetch=\&fixture;
    local *STDOUT;
    open STDOUT,'>',\my $messages or die $!;
    eval { main('--out',"$dir/$case",'--genes',$genes,'--check-portal') };
    return $@;
}
is(prepare('valid','demo'),'','indexed row and differently ordered Portal values agree');
is_deeply(\@ranges,[['100-'.(99+length $row),length $row]],'only the requested byte range is used');
my $file="$dir/valid/gtex8_DEMO.tsv.gz";
gunzip $file=>\my $tsv, Strict=>1 or die $GunzipError;
my @lines=split /\n/,$tsv;
is(scalar @lines,17383,'header plus one row for each sample');
is($lines[1],"DEMO\tGTEX-T1\t0\tOrgan\tTissue A\tM\t1",'zero TPM and first sample retained');
is($lines[-1],"DEMO\tGTEX-T17382\t2.5\tOrgan\tTissue A\tF\t17382",'final sample and TPM retained');
like(prepare('valid','DEMO'),qr/already exists/,'refuse an existing destination');
like(prepare('symbols','demo DEMO'),qr/unique gene symbols/,'case-insensitive duplicate genes rejected');
like(prepare('invalid','../demo'),qr/unique gene symbols/,'reject path components');
like(prepare('missing','OTHER'),qr/Missing or ambiguous/,'missing gene fails');
like(prepare('duplicate','DEMO'),qr/Invalid sample metadata/,'duplicate sample fails');
like(prepare('mismatch','DEMO'),qr/Portal mismatch/,'different tissue distribution fails');
like(prepare('corrupt','DEMO BAD'),qr/Invalid zlib stream/,'invalid second gene fails');
ok(!-e "$dir/corrupt/gtex8_DEMO.tsv.gz",'no partial gene set published on a bad response');
done_testing;
