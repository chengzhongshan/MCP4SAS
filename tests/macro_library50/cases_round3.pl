use strict;
use warnings;
use File::Basename qw(dirname);
use lib dirname(__FILE__);
use List::Util qw(min max sum);
use POSIX qw(ceil);
use SAS_Macro_Cases;

my ($cases, $record) = SAS_Macro_Cases::catalog(101);

# Five input shapes crossed with five inputs per shape for each primary macro.
sub family {
    my ($macro, $make) = @_;
    for my $variant (1 .. 5) {
        for my $shape (0 .. 4) {
            my ($title, $program, $expected, %extra) = $make->($shape, $variant);
            $record->($macro, "$title (variant $variant)", $program, $expected, %extra);
        }
    }
}

sub sas_string {
    my ($value) = @_;
    $value =~ s/'/''/g;
    return "'$value'";
}

sub rows {
    my ($table, $declarations, $data) = @_;
    my @statements = map { "$_; output;" } @$data;
    return join("\n", "data $table;", $declarations, @statements, 'stop;', 'run;', '');
}

sub collect_sql {
    my ($table, $expression, $order) = @_;
    return <<"SAS";
proc sql noprint;
    select $expression into :mcp_observed separated by ' ' from $table order by $order;
quit;
SAS
}

family('isBlank', sub {
    my ($shape, $v) = @_;
    my @inputs = ('', "%str(" . (' ' x $v) . ')', '0' x $v, "a$v b$v", "%nrstr(A&mark$v)");
    my @titles = ('empty argument', 'quoted whitespace', 'zero digits', 'embedded spaces', 'masked ampersand');
    return ("Detect blanks in $titles[$shape]", "%let ml_blank$v=$inputs[$shape];\n%let mcp_observed=%isBlank(&ml_blank$v);", $shape < 2 ? '1' : '0');
});

family('incr_value2div_by_num', sub {
    my ($shape, $v) = @_;
    my @input = ([$v * 3, 3, 0], [$v * 4 + 1, 4, 0], [$v * 5 + 2, 5, 1], [-$v * 4 - 1, 4, 0], [$v + .5, 2.5, 1]);
    my @titles = ('exact quotient', 'positive fractional quotient', 'next positive multiple', 'negative fractional quotient', 'decimal divisor');
    my ($n, $d, $multiple) = @{$input[$shape]};
    my $expected = ceil($n / $d) * ($multiple ? $d : 1);
    return ("Round up $titles[$shape]", "%let mcp_observed=%incr_value2div_by_num(numerator=$n,denominator=$d,get_value_or_fold=$multiple);", "$expected");
});

family('initcaps', sub {
    my ($shape, $v) = @_;
    my @input = ("mIxEd$v WORD", "ALPHA$v-BETA GAMMA", "item$v word_$v (alpha)", "r$v   VERY long", "SALES$v: REGION West");
    my $text = $input[$shape];
    my $expected = lc $text;
    $expected =~ s/(^| )([a-z])/$1 . uc($2)/ge;
    $expected =~ s/ +/ /g;
    return ('Capitalize space-delimited title ' . ($shape + 1), "%let mcp_observed=%initcaps(%str($text));", $expected);
});

family('remove_wrd', sub {
    my ($shape, $v) = @_;
    my $target = "red$v";
    my @input = ("$target oak", "oak $target elm", "oak elm $target", "oak $target $target elm", "oak ${target}bud $target elm");
    my @title = ('first token', 'middle token', 'last token', 'first duplicate only', 'exact token after a longer word');
    my @expected = ('oak', 'oak elm', 'oak elm', "oak $target elm", "oak ${target}bud elm");
    return ("Remove $title[$shape]", "%let mcp_observed=%remove_wrd($input[$shape],$target);", $expected[$shape]);
});

family('trunc_dsdname', sub {
    my ($shape, $v) = @_;
    my @input = (["run-$v.result", 1], ["abc_test${v}", 5], ["case${v}_" . ('q' x 35), 1], ["abc_def${v}_" . ('z' x 36), 5], ["short$v", 20]);
    my @title = ('collapse punctuation', 'strip prefix', 'cap long name at 32 characters', 'cap post-offset name at 32 characters', 'preserve a name when offset is beyond its end');
    my ($text, $start) = @{$input[$shape]};
    my $expected = $text;
    if ($start <= length $text) {
        $expected =~ s/\W+/_/g;
        $expected = substr($expected, $start - 1, 32);
    }
    return ("Dataset name should $title[$shape]", "%let mcp_observed=%trunc_dsdname($text,st_substr=$start);", $expected);
});

family('randombetween', sub {
    my ($shape, $v) = @_;
    my @ranges = ([$v, $v], [0, $v], [-2*$v, -$v], [-$v, $v], [100*$v, 100*$v + 1]);
    my ($lo, $hi) = @{$ranges[$shape]};
    my $samples = join "\n", map { "r=%randombetween($lo,$hi); if r < $lo or r > $hi or int(r) ne r then invalid+1;" } 1 .. 8;
    return ("Integer samples stay within [$lo,$hi]", <<"SAS", '0');
data _null_;
    invalid=0;
    $samples
    call symputx('mcp_observed',invalid,'G');
run;
SAS
});

family('newdatasetname', sub {
    my ($shape, $v) = @_;
    my $prefix = 'slot' . $v . $shape;
    my @occupied = ([], [''], ['', '1'], ['', '2'], ['', '1', '2', '3']);
    my @suffix = ('', '1', '2', '1', '4');
    my $setup = join "\n", map { "data work._$prefix$_; stop; run;" } @{$occupied[$shape]};
    my $proposal = $shape == 3 ? "slot $v$shape" : $prefix;
    return ('Use the first free name under collision pattern ' . ($shape + 1),
        "$setup\n%let mcp_observed=%newdatasetname($proposal);", "_$prefix$suffix[$shape]");
});

for my $macro (qw(checkds chk_sas_dsd)) {
    family($macro, sub {
        my ($shape, $v) = @_;
        my @title = ('populated member', 'empty member', 'absent member', 'mixed-case member', 'isolated library member');
        my $name = $shape == 3 ? 'ML@id@' : '@id@_ds';
        my $lib = $shape == 4 ? 'mllib' : 'work';
        my $setup = $shape == 4 ? 'libname mllib "%sysfunc(pathname(work))";' . "\n" : '';
        if ($shape != 2) {
            my @data = $shape == 1 ? () : ("item=$v");
            $setup .= rows("$lib.$name", 'length item 8;', \@data);
        }
        my $request = $shape == 3 ? lc($name) : $name;
        my $call = $macro eq 'checkds' ? "%checkds($lib.$request);\n%let mcp_observed=&dsd_exist;"
            : "%let mcp_observed=%chk_sas_dsd(lib=$lib,dsdname=$request);";
        $call .= "\nlibname mllib clear;" if $shape == 4;
        return ("Check $title[$shape]", $setup . $call, $shape == 2 ? '0' : '1');
    });
}

family('check_lib', sub {
    my ($shape, $v) = @_;
    my $alias = "t$v";
    my $assign = "libname $alias \"%sysfunc(pathname(work))\";";
    my @program = (
        '%let mcp_observed=%check_lib(WORK);',
        "%let mcp_observed=%check_lib($alias);",
        "$assign\n%let mcp_observed=%check_lib($alias);\nlibname $alias clear;",
        "$assign\nlibname $alias clear;\n%let mcp_observed=%check_lib($alias);",
        "$assign\n%let mcp_observed=%check_lib(" . uc($alias) . ");\nlibname $alias clear;",
    );
    my @title = ('built-in WORK', 'never assigned', 'assigned alias', 'cleared alias', 'uppercase alias lookup');
    # The built-in branch uses different case spellings to verify case folding.
    my @work = qw(WORK work Work wOrK woRK);
    $program[0] =~ s/WORK/$work[$v - 1]/;
    return ("Check libref $title[$shape]", $program[$shape], ($shape == 1 || $shape == 3) ? '0' : '1');
});

family('fmt_num_with_char', sub {
    my ($shape, $v) = @_;
    my @codes = ($v, -$v * 2, 0, $v + .25, 100 + $v);
    my $k = $codes[$shape];
    my @values = ([$k + 2, "High$v"], [$k, "Low $v"], [$k + 1, "Mid$v"]);
    push @values, [$k, "Low $v"] if $shape == 4;
    my @input = map { 'code=' . $_->[0] . '; label_text=' . sas_string($_->[1]) } @values;
    my @expected = ("$k:Low $v", ($k+1) . ":Mid$v", ($k+2) . ":High$v");
    my $program = rows('work.@id@_in', 'length label_text $20;', \@input);
    return ('Format unsorted numeric codes for input shape ' . ($shape + 1), $program . <<'SAS', join('|', @expected));
%fmt_num_with_char(work.@id@_in,code,label_text,f@id@x);
proc sql noprint;
    select distinct cats(code,':',strip(put(code,f@id@x.)))
        into :mcp_observed separated by '|' from work.@id@_in order by code;
quit;
SAS
});

family('SumOf', sub {
    my ($shape, $v) = @_;
    my @values = ([$v, 2*$v], [$v, '.A'], ['.A', '.'], [-$v, $v], [$v, '.']);
    my ($x, $y) = @{$values[$shape]};
    my @defined = grep { $_ !~ /^\./ } ($x, $y);
    my $expected = @defined ? sum(@defined) : '.';
    my $projection = '%SumOf(vars=a b) as total';
    if ($shape == 4) {
        $projection = 'a*3 as derived, %SumOf(vars=b,calculated=derived) as total';
        $expected = 3*$v;
    }
    return ('Sum observed values for missingness pattern ' . ($shape + 1), <<"SAS", "$expected", helpers => ['ntokens']);
data work.\@id\@_in; a=$x; b=$y; run;
proc sql noprint;
    create table work.\@id\@_out as select $projection from work.\@id\@_in;
    select total into :mcp_observed trimmed from work.\@id\@_out;
quit;
SAS
});

family('findxy', sub {
    my ($shape, $v) = @_;
    my @shapes = (
        [[$v, 2*$v], [$v + 2, 2*$v - 3]],
        [[-$v, $v], [-2*$v, -$v], [0, 2*$v]],
        [['.A', $v], [$v + 1, '.'], [$v + 3, $v - 1]],
        [[$v, -$v], [$v, -$v - 1], [$v, -$v + 1]],
        [[$v/2, -$v/2]],
    );
    my $data = $shapes[$shape];
    my @x = grep { $_ !~ /^\./ } map { $_->[0] } @$data;
    my @y = grep { $_ !~ /^\./ } map { $_->[1] } @$data;
    my @input = map { "x=$_->[0]; y=$_->[1]" } @$data;
    my $program = rows('work.@id@_in', '', \@input);
    return ('Check both pairs of extrema for input shape ' . ($shape + 1), $program . <<'SAS', join(',', min(@x), max(@x), min(@y), max(@y)));
%findxy(work.@id@_in,x,y,outdsd=work.@id@_out);
data _null_;
    set work.@id@_out;
    call symputx('mcp_observed',catx(',',minxx,maxxx,minyy,maxyy),'G');
run;
SAS
});

family('reorder_cols', sub {
    my ($shape, $v) = @_;
    my @orders = ([qw(Zed aBc Middle)], [qw(b_t b_1 a0)], [qw(u10 U2 a3)], [qw(m0 m00 ma)], [qw(zz aa Mm)]);
    my @names = map { "$_$v" } @{$orders[$shape]};
    my $assign = join ' ', map { "$names[$_]=" . ($_ + $v) . ';' } 0 .. $#names;
    my $expected = join ' ', sort map { lc } @names;
    return ('Sort descriptor names alphabetically for shape ' . ($shape + 1), <<"SAS", $expected);
data work.\@id\@_in; $assign run;
%reorder_cols(work.\@id\@_in);
proc sql noprint;
    select lowcase(name) into :mcp_observed separated by ' ' from dictionary.columns
        where libname='WORK' and memname=upcase('\@id\@_in') order by varnum;
quit;
SAS
});

family('shuffle_rows', sub {
    my ($shape, $v) = @_;
    my @values = ([$v], [$v, -$v], [$v, 0, $v], [$v, $v - 1, -$v, 2*$v], [-$v, -$v, 0, 1, 2]);
    my @values_to_check = @{$values[$shape]};
    my @input = map { "value=$_; flag=17" } @values_to_check;
    my $program = rows('work.@id@_in', '', \@input);
    my $expected = join ' ', map { "$_:17" } sort { $a <=> $b } @values_to_check;
    return ('Preserve shuffled row multiset for shape ' . ($shape + 1), $program . <<'SAS' . collect_sql('work.@id@_out', q{cats(value,':',flag)}, 'value'), $expected);
%shuffle_rows(work.@id@_in,%str(value,flag),work.@id@_out);
SAS
});

family('Scaleup_nrow_ncol', sub {
    my ($shape, $v) = @_;
    my @shapes = (
        [[1,1], [2,2]], [[1,1], [1,2], [2,2]], [[1,1], [1,2], [1,3]],
        [[1,1], [2,1], [3,1]], [[1,1], [2,3], [3,2], [1,3]],
    );
    my (%seen, %r, %c, @input, @expected);
    for my $pair (reverse @{$shapes[$shape]}) {
        my ($r, $c) = @$pair;
        my $value = $v * ($r + 2*$c);
        $seen{"$r:$c"} = $value;
        $r{$r} = $c{$c} = 1;
        push @input, "r=$r; c=$c; amount=$value";
    }
    for my $r (sort keys %r) {
        push @expected, map { "$r:$_:" . ($seen{"$r:$_"} // '.') } sort keys %c;
    }
    return ('Complete the grid for sparse shape ' . ($shape + 1), rows('work.@id@_in', '', \@input) . <<'SAS' . collect_sql('work.@id@_out', q{cats(r,':',c,':',amount)}, 'r,c'), join(' ', @expected));
%Scaleup_nrow_ncol(work.@id@_in,r,c,amount,work.@id@_out);
SAS
});

family('RepRegx2ValueInDsd', sub {
    my ($shape, $v) = @_;
    my @spec = (
        ['s/X/Y/', "X${v}X", 'above', "Y${v}Y", 'above'],
        ['s/^A/B/i', "a$v", "AB$v", "B$v", "BB$v"],
        ['s/[0-9]/N/', "x$v", "R${v}z", 'xN', 'RNz'],
        ['s/_/ /', "x_${v}_y", 'word', "x $v y", 'word'],
        ['s/z+\s*$/END/i', "a${v}ZZ", "Z${v}Z", "a${v}END", "Z${v}END"],
    );
    my ($regex, $left, $right, $first, $second) = @{$spec[$shape]};
    my $setup = 'data work.@id@_in; length x y $20; x=' . sas_string($left) . '; y=' . sas_string($right) . "; seq=$v; run;\n";
    return ('Apply regex to character columns for shape ' . ($shape + 1), $setup . <<"SAS", "$first|$second|$v");
%RepRegx2ValueInDsd(work.\@id\@_in,work.\@id\@_out,%str($regex),0);
data _null_;
    set work.\@id\@_out;
    call symputx('mcp_observed',catx('|',x,y,seq),'G');
run;
SAS
});

# Standard normal two-sided reference values, evaluated independently of SAS.
my @reference_p = (
    [0, 1], [.25, .802587348634153], [.5, .617075077451974], [.75, .453254704753737],
    [1, .317310507862914], [1.25, .211299547333711], [1.5, .133614402537716],
    [1.75, .0801183137276342], [2, .0455002638963584], [2.5, .0124193306515523],
    [3, .00269979606326019], [4, 6.33424836662398e-5], [5, 5.73303143758388e-7],
    [6, 1.97317529007540e-9], [7, 2.55962508777167e-12], [8, 1.24419211485436e-15],
    [8.5, 1.89590696444067e-17], [9, 2.25717681190768e-19], [10, 1.52397060483211e-23],
    [12, 3.55296422415536e-33],
);
family('zscroe2p', sub {
    my ($shape, $v) = @_;
    my $index = $shape == 4 ? 2*$v : $shape * 5 + $v - 1;
    my ($magnitude, $p) = @{$reference_p[$index]};
    my $second = $shape == 4 ? '.A' : -$magnitude;
    my $second_check = $shape == 4 ? 'missing(pval)' : "abs(pval-$p) <= $p*1e-7";
    return ("Check both tails for z=$magnitude" . ($shape == 4 ? ' and a missing Z score' : ''), <<"SAS", '2');
data work.\@id\@_in;
    seq=1; z=$magnitude; output;
    seq=2; z=$second; output;
run;
%zscroe2p(work.\@id\@_in,z,work.\@id\@_out);
proc sql noprint;
    select count(*) into :mcp_observed trimmed from work.\@id\@_out
    where (seq=1 and abs(pval-$p) <= $p*1e-7) or (seq=2 and $second_check);
quit;
SAS
});

sub selections {
    my ($items, $remaining, $ordered) = @_;
    return ('') unless $remaining;
    my @result;
    for my $i (0 .. $#$items) {
        my @rest = @$items;
        my $first = $rest[$i];
        splice @rest, $ordered ? $i : 0, $ordered ? 1 : $i+1;
        push @result, map { length($_) ? "$first,$_" : $first } selections(\@rest, $remaining - 1, $ordered);
    }
    return @result;
}

for my $macro (qw(combo permute)) {
    family($macro, sub {
        my ($shape, $v) = @_;
        my @shapes = ([2,1], [3,2], [4,2], [4,3], [5,3]);
        my ($n, $take) = @{$shapes[$shape]};
        my @items = map { $_ . $v } reverse(('A'..'E')[0 .. $n-1]);
        my @expected = sort { $a cmp $b } selections(\@items, $take, $macro eq 'permute');
        my @columns = map { ($macro eq 'combo' ? 'v' : 'r') . $_ } 1 .. $take;
        my $arguments = join ',', $take, @items;
        my $output = 'work.' . $macro;
        my $expression = "catx(','," . join(',', @columns) . ')';
        return ("Choose $take of $n with " . ($macro eq 'combo' ? 'source order' : 'all possible orders'),
            "%$macro($arguments);\ntitle;\n" . collect_sql($output, $expression, join(',', @columns)), join(' ', @expected));
    });
}

die 'Expected exactly 500 new library cases' unless @$cases == 500;
return $cases;
