package SAS_Macro_Cases;

use strict;
use warnings;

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
