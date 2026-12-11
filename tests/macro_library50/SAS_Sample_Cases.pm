package SAS_Sample_Cases;

use strict;
use warnings;
use Exporter 'import';
use SAS_Macro_Cases;

our @EXPORT_OK = qw(sample_catalog lit table collect assigned);

sub sample_catalog {
    my ($first) = @_;
    my ($cases, $record) = SAS_Macro_Cases::catalog($first);
    my $family = sub {
        my ($technique, $reference, $make) = @_;
        for my $variant (1 .. 5) {
            for my $shape (0 .. 3) {
                my ($title, $program, $expected) = $make->($shape, $variant);
                $record->('', "$title (input $variant)", $program, $expected,
                    technique => $technique, reference => "$reference.txt");
            }
        }
    };
    return ($cases, $family);
}

sub lit {
    my ($value) = @_;
    $value =~ s/'/''/g;
    return "'$value'";
}

sub table {
    my ($suffix, $attributes, @assignments) = @_;
    return join "\n", "data work.\@id\@_$suffix;", $attributes,
        (map { "$_; output;" } @assignments), 'stop;', 'run;', '';
}

sub collect {
    my ($suffix, $expression, $order) = @_;
    return <<"SAS";
proc sql noprint;
    select $expression into :mcp_observed separated by '~'
        from work.\@id\@_$suffix order by $order;
quit;
SAS
}

sub assigned {
    my ($expression) = @_;
    return <<"SAS";
data _null_;
    call symputx('mcp_observed',$expression,'G');
run;
SAS
}

1;
