#!/usr/bin/env perl
# Opt-in live regression. See tests/README_large_oda.md for prerequisites.
use strict;
use warnings;
use Cwd qw(abs_path);
use Digest::SHA qw(sha256_hex sha512);
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Getopt::Long qw(GetOptions);
use IO::Socket::INET;
use IO::Handle;
use IPC::Open3;
use JSON::PP;
use MIME::Base64 qw(encode_base64);
use Symbol qw(gensym);
use Time::HiRes qw(time);

my ($live, $help, $out, $keep);
my $runner = 'both';
my $python = $ENV{PIPELINE_PYTHON_BIN} || 'python';
GetOptions('live' => \$live, 'runner=s' => \$runner, 'out=s' => \$out,
           'python=s' => \$python, 'keep-files' => \$keep, 'help' => \$help) or die "Invalid options\n";
my $usage = "perl tests/run_live_oda_large_file.pl --live [--runner both|perl|python] [--python EXE] [--out NEW_DIRECTORY] [--keep-files]\n";
if ($help) { print $usage; exit 0 }
die "Requires an explicit --live flag and a configured ODA profile.\n$usage"
    unless $live && $runner =~ /\A(?:perl|python|both)\z/ && !@ARGV;
if (defined $out) {
    mkdir $out, 0700 or die "Choose a new results directory ($out): $!\n";
} else {
    $out = tempdir('SAS_Output_large_XXXXXXXX', DIR => "$Bin/..", CLEANUP => 0);
}
$out = abs_path($out);
chdir "$Bin/.." or die $!;
$| = 1;
print "Results in $out\n";
my $token = substr(sha256_hex(join('-',time,$$,rand())),0,16);
my $name = "m4s_$token.csv";
my $file = "$out/$name";
my $remote = "~/$name";
my $rows = 1_000_000;
my $bytes = $rows * 160 + 17;
my $json = JSON::PP->new->canonical->pretty;
my @results;

sub contents {
    open my $in, '<:raw', $_[0] or die "Cannot read $_[0]: $!";
    local $/;
    return scalar <$in>;
}
sub digest {
    my $hash = Digest::SHA->new(256);
    $hash->addfile($_[0], 'b');
    return $hash->hexdigest;
}
sub native {
    my ($path) = @_;
    return $path unless $^O eq 'cygwin';
    open my $fh, '-|', 'cygpath', '-m', $path or die $!;
    chomp(my $converted = <$fh>);
    close $fh or die "Cannot convert $path\n";
    return $converted;
}

# Use fixed-width, nonrepeating payloads. The same input goes to both runners.
print "Generating $bytes bytes of synthetic CSV data ...\n";
open my $csv, '>:raw', $file or die $!;
print $csv "id,value,payload\n" or die $!;
my $sum = 0;
for my $id (1..$rows) {
    my $value = ($id * 37 + 11) % 100003;
    $sum += $value;
    my $payload = encode_base64(substr(sha512("a$id").sha512("b$id"),0,108),'');
    printf $csv "%07d,%06d,%s\n", $id, $value, $payload or die $!;
}
close $csv or die $!;
die "Wrong fixture size or sum\n" unless (-s $file) == $bytes && $sum == 49999615708;
my $sha = digest($file);
my $program = do {local $/; <DATA>};
$program =~ s/__CSV__/$name/g;
open my $sas, '>:raw', "$out/read.sas" or die $!;
print $sas $program;
close $sas or die $!;

sub run_case {
    my ($lang) = @_;
    my $pl = $lang eq 'perl';
    my $dir = "$out/$lang";
    mkdir $dir, 0700 or die $!;
    my $id = "large_".$lang."_$token";
    my $native_dir = native($dir);
    my $path = sub { return $pl ? $_[0] : native($_[0]) };
    my @cmd = $pl ? ($^X, './run_sas_codes_or_files_in_ODA.pl')
                  : ($python, './run_sas_codes_or_files_in_ODA.py');
    push @cmd, '--persistent', '--session-id', $id, '--saspy-cfgname', 'oda', '--no-open-html';
    local %ENV = %ENV;
    @ENV{qw(SASPY_CFGNAME SASPY_CONFIG_NAME OPEN_RESULT SAS_ODA_AUTOLOAD_MACROS PERLMCP_SASPY_LOAD_MACROS)}
        = ('oda','oda',0,0,0);
    delete @ENV{qw(SAS_LOCAL_HOME_DIR SAS_LOCAL_MACRO_DIR SAS_ODA_MACRO_LOADING)};
    $ENV{MCP4SAS_PYTHON_STATE_DIR} = "$native_dir/state";
    $ENV{SAS_ODA_SESSION_DEBUG_LOG} = "$native_dir/session.log";
    if ($pl) {
        my $sock = IO::Socket::INET->new(LocalAddr=>'127.0.0.1',LocalPort=>0,Listen=>1) or die $!;
        $ENV{SAS_ODA_SESSION_PORT} = $sock->sockport;
        close $sock;
    }
    my $result = {runner=>$lang, seconds=>{}, passed=>JSON::PP::false};
    push @results, $result;
    my $run = sub {
        my ($stage, @args) = @_;
        print "$lang $stage\n";
        open my $stdout, '>:raw', "$dir/$stage.stdout" or die $!;
        open my $log, '>:raw', "$dir/$stage.stderr" or die $!;
        $log->autoflush(1);
        my $err = gensym();
        my $start = time;
        my $pid = open3(my $in, '>&'.fileno($stdout), $err, @cmd,
                        '--output-prefix', $path->("$dir/$stage"), @args);
        close $in;
        while (my $line = <$err>) {
            print $log $line;
            print STDERR $line if $line =~ /(?:Upload|Download) progress/;
        }
        waitpid($pid, 0);
        my $rc = $?;
        $result->{seconds}{$stage} = 0 + sprintf('%.3f',time - $start);
        close $stdout;
        close $log;
        die "$lang $stage failed, see $dir/$stage.stderr and .stdout\n" if $rc;
    };
    my $check_remote = sub {
        my ($stage,$want) = @_;
        $run->($stage,'--file-info',$remote);
        my ($exists,$size);
        if ($pl) {
            my $info = contents("$dir/$stage.stdout");
            ($exists) = $info =~ /^EXISTS[ \t]+([01])\b/m;
            ($size) = $info =~ /^SIZE[ \t]+(\d+)/m;
        } else {
            my $info = decode_json(contents("$dir/$stage/result.json"))->{file_info}{$remote};
            ($exists,$size) = @$info{qw(exists size)};
        }
        die "Unexpected remote status for $stage\n" unless defined($exists) && !!$exists == !!$want;
        die "Remote size mismatch\n" if $want && (!defined($size) || $size != $bytes);
    };

    my $owned = 0;
    eval {
        $check_remote->('before',0);
        $owned = 1;
        $run->('upload','--upload-file',$path->($file));
        $check_remote->('info',1);
        $result->{remote_bytes} = $bytes;
        $run->('read','--file',$path->("$out/read.sas"));
        my $log = contents("$dir/read/output.html.info.txt");
        die "SAS row validation failed\n" if $log =~ /^\s*(?:ERROR|WARNING)(?:\s+\d+-\d+)?:/m
            || $log !~ /^\s*M4S_VERIFIED_ROWS_1000000_TOTAL_49999615708_BAD_0\s*$/m;
        $result->{rows} = $rows;
        $result->{sum} = $sum;
        my $copy = "$dir/download.csv";
        $run->('download','--download-file',$remote,'--download-local-path',$path->($copy));
        $result->{sha256} = digest($copy);
        die "Downloaded content differs\n" unless (-s $copy) == $bytes && $result->{sha256} eq $sha;
        unlink $copy or die "$copy: $!" unless $keep;
        for my $action (qw(upload download)) {
            my $text = contents("$dir/$action.stderr");
            # Perl may redraw a single terminal line using carriage returns.
            $text =~ s/\r\n?/\n/g;
            my @pct = $text =~ /^\Q$action\E progress .*?(\d+)%/gmi;
            die "Invalid $action progress\n" unless @pct >= 3 && $pct[0] == 0 && $pct[-1] == 100;
            for my $i (1..$#pct) {
                die "Non-increasing $action progress\n" unless $pct[$i] > $pct[$i-1];
            }
            die "Progress leaked to stdout\n" if contents("$dir/$action.stdout") =~ /\Q$action\E progress /i;
            $result->{progress}{$action} = [map {0+$_} @pct];
        }
    };
    my $error = $@;
    if ($owned) {
        eval {
            $run->('delete','--delete-file',$remote);
            $check_remote->('after',0);
            $result->{remote_removed} = JSON::PP::true;
        };
        $error .= "Check the temporary remote path $remote. $@" if $@;
    }
    # Stop only this test's private backend. ENDSAS would be classified as
    # unexpected SAS termination by a persistent runner.
    eval {
        if (!$pl) {
            $run->('close','--kill-saspy-sessions');
        } elsif (-f "$dir/session.log" && index(contents("$dir/session.log"),$id) >= 0) {
            require lib;
            lib->import("$Bin/../MCPDeps");
            require SAS_ODA_Runner;
            my $response = SAS_ODA_Runner::_call_session_server({cmd=>'shutdown'},5);
            die "Test server shutdown failed\n" unless ($response->{status}//'') eq 'ok';
        }
    };
    $error .= $@ if $@;
    die $error if length $error;
    $result->{passed} = JSON::PP::true;
    print "$lang PASS: $rows rows, $bytes bytes, SHA-256 matched, remote copy removed.\n";
}

my $failed = 0;
for my $lang ($runner eq 'both' ? qw(python perl) : ($runner)) {
    eval { run_case($lang) };
    if ($@) { warn $@; $failed = 1 }
    open my $summary, '>:raw', "$out/verification.json" or die $!;
    print $summary $json->encode({target=>'oda', input_bytes=>$bytes, input_sha256=>$sha, results=>\@results});
    close $summary or die $!;
}
unlink $file or die "$file: $!" unless $keep || $failed;
exit $failed;

__DATA__
filename m4sdata "~/__CSV__" encoding="utf-8";
data work.m4stest;
  infile m4sdata dsd dlm=',' lrecl=512 firstobs=2 truncover end=last;
  length payload $144;
  retain bad total 0;
  input id :best32. value :best32. payload :$144.;
  if id ne _n_ or value ne mod(_n_*37+11,100003)
     or lengthn(payload) ne 144 or lengthn(_infile_) ne 159 then bad+1;
  total+value;
  if last then do;
    rows=_n_;
    put "M4S_VERIFY " rows= total= best32. bad=;
    if rows ne 1000000 or total ne 49999615708 or bad ne 0 then put "ERROR: large CSV validation failed";
    else put "M4S_VERIFIED_ROWS_1000000_TOTAL_49999615708_BAD_0";
    output;
  end;
  keep rows total bad;
run;
filename m4sdata clear;
proc print data=work.m4stest noobs;run;
