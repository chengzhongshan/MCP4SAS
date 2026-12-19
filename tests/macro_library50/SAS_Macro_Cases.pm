package SAS_Macro_Cases;

use strict;
use warnings;

# Only trust records from the runtime section, never echoed source or a
# success marker printed before another case aborted this submission.
sub batch_evidence {
    my ($response, $runtime, $batch) = @_;
    my $state = $response->{structuredContent} || {};
    my $ok = !$response->{isError} && ($state->{status} // '') eq 'COMPLETE'
        && ($state->{exit_code} // '') eq '0';
    return log_evidence($ok, $runtime, $batch);
}

sub python_evidence {
    my ($status, $result, $exit) = @_;
    return 0 unless defined $exit && !$exit && $status->{complete} && $status->{success}
        && ($status->{state} // '') eq 'completed' && !$result->{error}
        && ($status->{runtime} // '') eq 'python' && ($result->{runtime} // '') eq 'python';
    return 0 if grep { ($_->{exit_code} // '') ne '0' } ($status, $result, $result->{diagnostics} || {});
    return 1;
}

sub log_evidence {
    my ($ok, $runtime, $batch) = @_;
    my %expected = map { $_->{id} => 1 } @$batch;
    my %count;
    $count{$_}++ for $runtime =~ /^MCP4SAS_LIBRARY_PASS=([^\s]+)[ \t]*\r?$/mg;
    my @errors = $runtime =~ /^[ \t]*(ERROR(?: +\d+-\d+)?:[^\r\n]*)/mgi;
    my @unexpected = sort grep { !$expected{$_} } keys %count;
    my $clean = $ok && !@errors && !@unexpected
        && !grep { ($count{$_} // 0) != 1 } keys %expected;
    return { clean => $clean ? 1 : 0, errors => \@errors, count => \%count, unexpected => \@unexpected };
}

sub catalog {
    my ($first) = @_;
    my @cases;
    my $record = sub {
        my ($macro, $title, $program, $expected, %extra) = @_;
        my $id = sprintf 'ML%02d', $first + @cases;
        $program =~ s/\@id\@/lc $id/ge;
        my $literal = $expected;
        $literal =~ s/'/''/g;
        my $source = <<"SAS";
options mautolocdisplay merror serror validvarname=v7;
%let mcp_observed=;
$program
quit;
data _null_;
    length actual \$1000;
    actual=compbl(strip(symget('mcp_observed')));
    if actual='$literal' then put 'MCP4SAS_LIBRARY_PASS=$id';
    else put 'ERROR: MCP4SAS_LIBRARY_FAIL=$id ' actual=;
run;
SAS
        push @cases, { id => $id, title => $title, macro => $macro,
            source => $source, expected => $expected, %extra };
    };
    return (\@cases, $record);
}

1;
