#!/usr/bin/env perl
# Read private live evidence locally. Only counts, timings and digests leave this script.
use strict;
use warnings;
use FindBin qw($Bin);
use lib $Bin, "$Bin/../../MCPDeps";
use Digest::SHA qw(sha256_hex);
use Getopt::Long qw(GetOptions);
use JSON::PP;
use SAS_Macro_Cases;
use SAS_ODA_Macro_Work;

my $library;
GetOptions('library=s' => \$library) && $library && @ARGV
    or die "Usage: perl compare_round11.pl --library MACROS RUN_DIR [RUN_DIR ...]\n";

sub read_bytes {
    my ($path) = @_;
    open my $file, '<:raw', $path or die "Cannot read $path: $!\n";
    local $/;
    return scalar <$file>;
}

my $reference = decode_json(read_bytes("$Bin/results_round11.json"));
my $catalog = do "$Bin/cases_round11.pl" or die "$@ $!";
my $index = SAS_ODA_Macro_Work::library_index($library);
my $sources = SAS_ODA_Macro_Work::sources_for_cases($index, $catalog);
my $hashes = $reference->{macro_file_sha256};
die "Library size changed\n" unless keys(%$hashes) == keys(%$sources);
for my $name (keys %$hashes) {
    die "Different library file for $name\n" unless exists $sources->{lc $name}
        && sha256_hex($sources->{lc $name}) eq $hashes->{$name};
}

my %runs;
for my $dir (@ARGV) {
    my $data = decode_json(read_bytes("$dir/results.json"));
    my $profile = $data->{profile};
    # The original Perl reports predate the runner field.
    my $runner = $data->{runner} // ($data->{execution} =~ /^Perl server\.pl / ? 'perl-mcp' : '');
    my $key = "$runner/$profile";
    die "Unknown or duplicate run\n" unless $runner =~ /^(?:perl-mcp|python-files|python-script)$/
        && $profile =~ /^(?:oda|winlocal_com)$/ && !exists $runs{$key};
    my $rows = $data->{results};
    die "Expected all 500 Round 11 cases in $key\n" unless $data->{round} == 11 && @$rows == 500;
    my (%jobs, %inputs, %first);
    for my $i (0..499) {
        my $row = $rows->[$i];
        my $ref = $reference->{cases}[$i];
        my $id = $ref->{id};
        my $job = $row->{submission};
        my $input = $row->{input_mode};
        die "Invalid submission for $key $id\n" unless $job =~ /^ML\d{4}(?:-ML\d{4})?$/
            && ($input eq 'file' || $input eq ($runner eq 'perl-mcp' ? 'inline' : 'stdin'));
        for my $field (qw(id macro source_sha256 expected_sha256 status)) {
            die "$key $id differs in $field\n" unless $row->{$field} eq $ref->{$field};
        }
        die "Unverified case $key $id\n" unless $row->{status} eq 'pass' && $row->{terminal} eq 'COMPLETE'
            && ($row->{exit_code} // '') eq '0' && $row->{marker_count} == 1 && $row->{assertion_marker}
            && ref $row->{missing_provenance} eq 'ARRAY' && !@{$row->{missing_provenance}}
            && ref $row->{unexpected_markers} eq 'ARRAY' && !@{$row->{unexpected_markers}}
            && ($row->{sas_errors} // '') eq '0'
            && sha256_hex(read_bytes("$dir/$id.sas")) eq $ref->{source_sha256};
        $first{$job} //= $row;
        die "Inconsistent submission metadata for $key $job\n"
            unless $first{$job}{input_mode} eq $input
                && $first{$job}{elapsed_seconds} == $row->{elapsed_seconds};
        $inputs{$input}++;
        push @{$jobs{$job}}, $catalog->[$i];
    }
    my ($warnings, $conversions, $notes, $seconds) = (0) x 4;
    for my $job (sort keys %jobs) {
        my $batch = $jobs{$job};
        $seconds += $first{$job}{elapsed_seconds};
        my $log = read_bytes("$dir/$job.log");
        my ($runtime) = $log =~ /^=== SAS Log ===\r?\n(.*?)(?:^=== Output ===|\z)/ms;
        die "Missing runtime log for $key $job\n" unless defined $runtime;
        if ($runner eq 'perl-mcp') {
            my $reply = decode_json(read_bytes("$dir/$job.mcp.json"));
            die "MCP evidence failed for $key $job\n"
                unless SAS_Macro_Cases::batch_evidence($reply, $runtime, $batch)->{clean};
        } else {
            my $result = decode_json(read_bytes("$dir/$job/result.json"));
            my $status = decode_json(read_bytes("$dir/$job/output.html.run.status.json"));
            my $code = "ods graphics off;\n";
            if ($profile eq 'oda') {
                my $subset = SAS_ODA_Macro_Work::sources_for_cases($index, $batch);
                $code .= SAS_ODA_Macro_Work::prelude($subset, 0);
            }
            $code .= join "\n", map { $_->{source} } @$batch;
            die "Unexpected submitted code or macro discovery for $key $job\n"
                if index($result->{processed_code}, $code) < 0
                || grep { ref $result->{dependencies}{$_} ne 'ARRAY' || @{$result->{dependencies}{$_}} }
                    qw(uploads local_macros remote_macros);
            die "Python evidence failed for $key $job\n"
                unless SAS_Macro_Cases::python_evidence($status, $result, $first{$job}{exit_code})
                    && SAS_Macro_Cases::log_evidence(1, $runtime, $batch)->{clean};
        }
        $warnings += () = $runtime =~ /^\s*WARNING(?: \d+-\d+)?:/mg;
        $conversions += () = $runtime =~ /^NOTE: .*?values have been converted/mg;
        $notes += () = $runtime =~ /^NOTE: (?!MCP4SAS staged source)/mg;
    }
    $runs{$key} = { verified => scalar @$rows, submissions => scalar keys %jobs, input_modes => \%inputs,
        execution_seconds => 0 + sprintf('%.2f', $seconds), warning_lines => $warnings, sas_errors => 0,
        conversion_notes => $notes ? $conversions : undef };
}
print JSON::PP->new->canonical->pretty->encode({
    round => 11, reference => 'results_round11.json', macro_files => scalar keys %$hashes,
    runs => \%runs,
});
