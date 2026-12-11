use strict;
use warnings;
use File::Basename qw(dirname);
use lib dirname(__FILE__);
use Digest::MD5 qw(md5_hex);
use List::Util qw(sum);
use POSIX qw(strftime);
use Time::Local qw(timegm_modern);
use SAS_Sample_Cases qw(sample_catalog lit table collect assigned);

my ($cases, $family) = sample_catalog(1601);
my $functions = 'SAS Functions by Example';
my $learning = "Learning SAS by Example A Programmer's Guide";
my $tips = 'In the Know...SAS Tips and Techniques From Around the Globe, Second Edition';
my $report = "Carpenter's Complete Guide to the SAS REPORT Procedure";
my $statistics = 'Applied Statistics and the SAS Programming Language, Fourth Edition';
my $multivariate = 'Multivariate Data Reduction and Discrimination with SAS Software';
my $sql = 'PROC SQL Beyond the Basics Using SAS';

$family->('yrdif_age_at_birthday', $functions, sub {
    my ($shape, $v) = @_;
    my $month = $v + 2;
    my $birth = 1970 + $v;
    my $year = 2000 + 2*$v;
    my ($day, $offset) = @{[[14, -1], [15, 0], [16, 0], [1, -1]]->[$shape]};
    return ('Calculate completed years around a birthday', assigned(
        "floor(yrdif(mdy($month,15,$birth),mdy($month,$day,$year),'AGE'))"),
        $year - $birth + $offset);
});

$family->('holiday_fixed_and_weekday_rules', $functions, sub {
    my ($shape, $v) = @_;
    my $year = 2020 + $v;
    my ($name, $month, $day) = @{[['NEWYEAR',1,1], ['USINDEPENDENCE',7,4],
        ['CHRISTMAS',12,25], ['THANKSGIVING',11,1]]->[$shape]};
    if ($name eq 'THANKSGIVING') {
        my $weekday = (gmtime timegm_modern(0,0,0,1,10,$year))[6];
        $day += (4 - $weekday) % 7 + 21;
    }
    return ('Resolve a named holiday to its calendar date', assigned(
        "put(holiday('$name',$year),yymmddn8.)"), sprintf('%04d%02d%02d',$year,$month,$day));
});

$family->('week_number_three_calendar_conventions', $functions, sub {
    my ($shape, $v) = @_;
    my $year = 2018 + $v;
    my ($month, $day) = @{[[1,1], [1,4], [12,29], [12,31]]->[$shape]};
    my @date = gmtime timegm_modern(0,0,0,$day,$month-1,$year);
    my $expected = join ':', map { 0 + strftime("%$_", @date) } qw(U W V);
    return ('Compare Sunday, Monday, and ISO week numbers at year boundaries', assigned(
        "cats(week(mdy($month,$day,$year),'U'),':',week(mdy($month,$day,$year),'W'),':',week(mdy($month,$day,$year),'V'))"),
        $expected);
});

$family->('call_sortn_in_place_special_missing', $functions, sub {
    my ($shape, $v) = @_;
    my @inputs = @{[['.A', $v, -$v, '.'], [$v+1, '.Z', '.', $v], [0, '.A', $v, '.Z'],
        ['.Z', -$v, '.A', -$v]]->[$shape]};
    my %missing_order = ('.' => -100, '.A' => -99, '.Z' => -74);
    my @sorted = sort { ($missing_order{$a} // $a) <=> ($missing_order{$b} // $b) } @inputs;
    my $initial = join ' ', @inputs;
    my $expected = join ':', @sorted;
    return ('Sort a DATA step numeric array in place with special missing values', <<"SAS", $expected);
data _null_;
    array values[4] ($initial);
    length observed \$80 token \$12;
    call sortn(of values[*]);
    do i=1 to dim(values);
        token=strip(put(values[i],best12.));
        if missing(values[i]) and values[i] ne . then token=cats('.',token);
        observed=catx(':',observed,token);
    end;
    call symputx('mcp_observed',observed,'G');
run;
SAS
});

$family->('allcomb_unordered_pairs_without_repeats', $functions, sub {
    my ($shape, $v) = @_;
    my @pool = sort { $a <=> $b } map { $v + $_ } (0, 2 + $shape, 7, 12 - $shape);
    my $expected = join '~', map {
        my $i = $_;
        map { "$pool[$i]:$pool[$_]" } $i+1 .. $#pool;
    } 0 .. $#pool-1;
    my $initial = join ' ', reverse @pool;
    return ('Enumerate each two-element combination exactly once', <<"SAS" . collect('combos',q{cats(lo,':',hi)},'lo,hi'), $expected);
data work.\@id\@_combos;
    array pool[4] ($initial);
    do iteration=1 to comb(dim(pool),2);
        call allcomb(iteration,2,of pool[*]);
        lo=min(pool[1],pool[2]);
        hi=max(pool[1],pool[2]);
        output;
    end;
run;
SAS
});

$family->('quote_double_embedded_delimiters', $functions, sub {
    my ($shape, $v) = @_;
    my $quote = $shape % 2 ? "'" : '"';
    my $value = ('a"b', "O'Neil", 'a""b', "a''b")[$shape] . ":$v";
    my $quoted = $value;
    $quoted =~ s/\Q$quote\E/$quote$quote/g;
    $quoted = $quote . $quoted . $quote;
    # Hex checks the exact delimiters and the restored string.
    my $expected = uc unpack('H*',$quoted) . ':' . uc unpack('H*',$value);
    my $quoted_width = 2 * length $quoted;
    my $value_width = 2 * length $value;
    my ($value_literal, $quote_literal) = map { lit($_) } ($value, $quote);
    return ('Double embedded quote characters and recover the original bytes', <<"SAS", $expected);
data _null_;
    length value quoted \$80;
    value=$value_literal;
    quoted=quote(trim(value),$quote_literal);
    call symputx('mcp_observed',cats(put(quoted,\$hex$quoted_width.),':',
        put(dequote(quoted),\$hex$value_width.)),'G');
run;
SAS
});

$family->('transtrn_delete_versus_tranwrd_blank', $functions, sub {
    my ($shape, $v) = @_;
    my $value = ("A##B$v", "##A$v##", "A####$v", "A$v#B")[$shape];
    my $removed = $value;
    my $spaced = $value;
    $removed =~ s/##//g;
    $spaced =~ s/##/ /g;
    $spaced =~ s/\A +| +\z//g;
    my $expected = length($removed).':'.length($spaced).':'.$removed;
    my $literal = lit($value);
    return ('Compare deletion with the blank replacement rule', <<"SAS", $expected);
data _null_;
    value=$literal;
    removed=transtrn(value,'##',trimn(' '));
    spaced=tranwrd(value,'##',trimn(' '));
    call symputx('mcp_observed',cats(lengthn(removed),':',lengthn(strip(spaced)),':',removed),'G');
run;
SAS
});

$family->('md5_digest_of_punctuation_bytes', $learning, sub {
    my ($shape, $v) = @_;
    my $value = ('rs:', '% & ; ', 'a~/b~', "O'Brien | ")[$shape] . $v;
    return ('Preserve literal punctuation through preflight and validate the digest',
        assigned('put(md5('.lit($value).'),$hex32.)'), uc md5_hex($value));
});

$family->('complev_insert_delete_substitute', $functions, sub {
    my ($shape, $v) = @_;
    my $original = 'AX'.$v.'YZ';
    my ($changed, $distance) = @{[['AAXB'.$v.'YZ',2], ['A'.$v.'YZ',1],
        ['AX'.$v.'QZ',1], ['QX'.$v.'YR',2]]->[$shape]};
    return ('Measure edit distance for insertion, deletion, and substitution',
        assigned('complev('.lit($original).','.lit($changed).')'), $distance);
});

$family->('fcmp_bounded_piecewise_function', $tips, sub {
    my ($shape, $v) = @_;
    my $lo = 3 + $v;
    my $hi = $lo + 2*$v + $shape;
    my @inputs = ($lo-1, $lo, $hi-1, $hi, $hi+3);
    my $expected = join '~', map {
        $_ < $lo ? -1 : $_ >= $hi ? 2*$hi : 2*$_ + 1
    } @inputs;
    my $rows = join ', ', @inputs;
    return ('Compile and call a user function with exact breakpoint behavior', <<"SAS" . collect('scores','score','seq'), $expected);
proc fcmp outlib=work.\@id\@_functions.core;
    function mcp_bound(x,lo,hi);
        if x < lo then return(-1);
        if x >= hi then return(2*hi);
        return(2*x+1);
    endsub;
run;
options cmplib=work.\@id\@_functions;
data work.\@id\@_scores;
    seq=0;
    do x=$rows;
        seq+1;
        score=mcp_bound(x,$lo,$hi);
        output;
    end;
run;
options cmplib=_null_;
SAS
});

$family->('generation_group_relative_versions', 'The Complete Guide to SAS Indexes', sub {
    my ($shape, $v) = @_;
    my @values = ($v, $v+$shape+5, -$v);
    my $create = join '', map { "data work.\@id\@_gen(genmax=4); value=$_; run;\n" } @values;
    return ('Read current and earlier generations of a WORK member', $create . <<'SAS' .
data work.@id@_history;
    set work.@id@_gen(gennum=-2) work.@id@_gen(gennum=-1) work.@id@_gen;
    seq=_n_;
run;
SAS
        collect('history','value','seq'), join('~', @values));
});

$family->('composite_index_column_order', 'The Complete Guide to SAS Indexes', sub {
    my ($shape, $v) = @_;
    my @keys = @{[[qw(a b)], [qw(b c)], [qw(c a)], [qw(c b a)]]->[$shape]};
    my $keys = join ' ', @keys;
    my @rows = map { "a=$_; b=" . ($_+$v) . "; c=" . (2*$_+$shape) } 1..$v;
    my $expected = join '~', map { "$keys[$_]:".(8*$_) } 0..$#keys;
    return ('Verify component order and byte offsets of a composite index', table('sample','length a b c 8;',@rows) . <<"SAS", $expected);
proc datasets lib=work nolist;
    modify \@id\@_sample;
    index create composite=($keys) / unique;
quit;
proc sql noprint;
    select cats(lowcase(name),':',indxpos) into :mcp_observed separated by '~'
    from dictionary.indexes
    where libname='WORK' and memname=upcase('\@id\@_sample') and upcase(indxname)='COMPOSITE'
    order by indxpos;
quit;
SAS
});

$family->('transpose_idlabel_output_metadata', 'Working with the SAS System', sub {
    my ($shape, $v) = @_;
    my @keys = @{[[qw(A B)], [qw(C A B)], [qw(D B)], [qw(D C A)]]->[$shape]};
    my @sorted = sort @keys;
    my @rows = map { "key='$_'; display='Label $_ $v'; amount=$v" } @keys;
    my $expected = join '~', map { "$_:Label $_ $v" } @sorted;
    return ('Promote IDLABEL text to labels on transposed variables',
        table('input','length key $1 display $20;',@rows) . <<'SAS', $expected);
proc transpose data=work.@id@_input out=work.@id@_wide;
    id key;
    idlabel display;
    var amount;
run;
proc sql noprint;
    select cats(name,':',label) into :mcp_observed separated by '~'
    from dictionary.columns
    where libname='WORK' and memname=upcase('@id@_wide') and lengthn(name)=1
    order by name;
quit;
SAS
});

$family->('report_break_after_and_grand_total', $report, sub {
    my ($shape, $v) = @_;
    my @groups = @{[[1,1,2], [1,2,2,3], [2,2,3,3,3], [1,3,3,3]]->[$shape]};
    my (%total, @rows);
    for my $i (0..$#groups) {
        my $amount = $v + $i;
        $total{$groups[$i]} += $amount;
        push @rows, "grp=$groups[$i]; seq=$i; amount=$amount";
    }
    my $expected = join '~', sum(values %total), map { $total{$_} } sort keys %total;
    return ('Check PROC REPORT group and grand summary rows',
        table('input','',@rows) . <<'SAS', $expected);
proc report data=work.@id@_input nowd out=work.@id@_report;
    column grp seq amount;
    define grp / order;
    define seq / order;
    define amount / analysis sum;
    break after grp / summarize;
    rbreak after / summarize;
run;
proc sql noprint;
    select amount into :mcp_observed separated by '~' from work.@id@_report
    where not missing(_break_) order by grp;
quit;
SAS
});

$family->('tabulate_grand_denominator_percent', 'PROC TABULATE by Example', sub {
    my ($shape, $v) = @_;
    my @groups = ((1) x ($shape+1), (2) x ($v+1), (3) x 2);
    my @rows = map { "grp=$_" } @groups;
    my $n = @groups;
    my $expected = join '~', map { "$_:".int(100000 * $_/$n + .5) } ($shape+1, $v+1, 2, $n);
    return ('Measure class counts and percentages against the table grand total',
        table('input','',@rows) . <<'SAS', $expected);
proc tabulate data=work.@id@_input out=work.@id@_tab;
    class grp;
    table grp all, n pctn;
run;
proc sql noprint;
    select name into :mcp_pct trimmed from dictionary.columns
    where libname='WORK' and memname=upcase('@id@_tab') and upcase(name) like 'PCTN%';
    select cats(n,':',round(1000*&mcp_pct)) into :mcp_observed separated by '~'
    from work.@id@_tab order by missing(grp), grp;
quit;
SAS
});

$family->('frequency_binary_interrater_kappa', $statistics, sub {
    my ($shape, $v) = @_;
    my ($a,$b,$c,$d) = ($v+5, $shape+1, $v+$shape+1, 7+$v);
    my $n = $a+$b+$c+$d;
    my $agreement = ($a+$d)/$n;
    my $chance = (($a+$b)*($a+$c)+($c+$d)*($b+$d))/$n**2;
    my $expected = int(100000*($agreement-$chance)/(1-$chance)+.5);
    my $setup = table('input','',"rater1=1; rater2=1; n=$a","rater1=1; rater2=2; n=$b",
        "rater1=2; rater2=1; n=$c","rater1=2; rater2=2; n=$d");
    return ('Compare Cohen kappa with the observed and chance agreement formula',
        $setup . <<'SAS', $expected);
proc freq data=work.@id@_input;
    tables rater1*rater2 / agree;
    weight n;
    output out=work.@id@_stat kappa;
run;
proc sql noprint;
    select round(100000*_kappa_) into :mcp_observed trimmed from work.@id@_stat;
quit;
SAS
});

$family->('stratified_srs_without_replacement', $statistics, sub {
    my ($shape, $v) = @_;
    my $draws = $shape+2;
    my $seed = 1020+$v;
    my @rows = map { "grp=1; id=$_" } 1 .. 7+$v;
    push @rows, map { "grp=2; id=$_" } 21 .. 28+$v;
    my $expected = "1:$draws:$draws~2:$draws:$draws";
    return ('Check unique selections and allocation from unequal strata',
        table('input','',@rows) . <<"SAS", $expected);
proc surveyselect data=work.\@id\@_input method=srs sampsize=$draws seed=$seed
    out=work.\@id\@_selected noprint;
    strata grp;
run;
proc sql noprint;
    select cats(grp,':',count(*),':',count(distinct id)) into :mcp_observed separated by '~'
    from work.\@id\@_selected group by grp order by grp;
quit;
SAS
});

$family->('regression_press_leave_one_out_residuals', 'Regression and ANOVA  An Integrated Approach Using SAS Software', sub {
    my ($shape, $v) = @_;
    my @x = (-2, -1, 0, 2, 4);
    my @y = map { $v + 2*$_ + ($shape+1)*$_**2 } @x;
    my (@rows, @expected);
    for my $i (0..$#x) {
        push @rows, "x=$x[$i]; y=$y[$i]";
        my @kept = grep { $_ != $i } 0..$#x;
        my $mean_x = sum(@x[@kept]) / @kept;
        my $mean_y = sum(@y[@kept]) / @kept;
        my $slope = sum(map { ($x[$_]-$mean_x)*($y[$_]-$mean_y) } @kept) /
            sum(map { ($x[$_]-$mean_x)**2 } @kept);
        my $residual = $y[$i] - ($mean_y + $slope*($x[$i]-$mean_x));
        push @expected, ($residual < 0 ? -1 : 1)*int(abs($residual)*10000+.5);
    }
    return ('Verify PROC REG PRESS residuals against five independent leave-one-out fits',
        table('input','',@rows) . <<'SAS' . collect('press','round(10000*press)','x'), join('~', @expected));
proc reg data=work.@id@_input noprint;
    model y=x;
    output out=work.@id@_press press=press;
quit;
SAS
});

$family->('cronbach_alpha_from_covariance', $multivariate, sub {
    my ($shape, $v) = @_;
    my @a = (1,2,4,7,9,11);
    my @b = map { $v + $_*($shape+1) } (1,3,3,7,10,10);
    my @c = map { $_+$v } (2,3,5,5,9,12);
    my @total = map { $a[$_]+$b[$_]+$c[$_] } 0..$#a;
    my $css = sub {
        my $mean = sum(@_)/@_;
        return sum(map { ($_-$mean)**2 } @_);
    };
    my $alpha = 1.5 * (1 - ($css->(@a)+$css->(@b)+$css->(@c))/$css->(@total));
    my @rows = map { "a=$a[$_]; b=$b[$_]; c=$c[$_]" } 0..$#a;
    return ('Compare raw Cronbach alpha with the ratio of item and total variances',
        table('input','',@rows) . <<'SAS', int(100000*$alpha+.5));
ods output CronbachAlpha=work.@id@_alpha;
proc corr data=work.@id@_input alpha nomiss;
    var a b c;
run;
ods output close;
proc sql noprint;
    select round(100000*alpha) into :mcp_observed trimmed from work.@id@_alpha
    where upcase(variables)='RAW';
quit;
SAS
});

$family->('distance_euclidean_matrix_named_objects', $multivariate, sub {
    my ($shape, $v) = @_;
    my ($a, $b) = ($shape+2, $v+5);
    my $hypotenuse = int(10000 * sqrt($a**2 + $b**2) + .5);
    my $expected = "A:0:".($a*10000).":".($b*10000)."~B:".($a*10000).":0:$hypotenuse~C:".($b*10000).":$hypotenuse:0";
    my $setup = table('input','length subject $1;',
        "subject='A'; x=0; y=0","subject='B'; x=$a; y=0","subject='C'; x=0; y=$b");
    return ('Verify diagonal, symmetry, and the Euclidean distance between three named rows',
        $setup . <<'SAS' . collect('distance',q{cats(subject,':',round(10000*A),':',round(10000*B),':',round(10000*C))},'subject'), $expected);
proc distance data=work.@id@_input method=euclid shape=square out=work.@id@_distance;
    var interval(x y);
    id subject;
run;
SAS
});

$family->('fastclus_seeded_cluster_centroids', $multivariate, sub {
    my ($shape, $v) = @_;
    my ($left, $right) = ($v, $v+30+2*$shape);
    my ($n_left, $n_right) = ($shape+1, $v);
    my @x = ((map { ($left-1, $left+1) } 1..$n_left),
        (map { ($right-2, $right+2) } 1..$n_right));
    my $setup = table('input','',map { "x=$_" } @x)
        . table('seeds','',"x=$left","x=$right");
    my $expected = join '~', (2*$n_left).":$left", (2*$n_right).":$right";
    return ('Recover two known centroids given separate seed positions', $setup . <<'SAS', $expected);
proc fastclus data=work.@id@_input seed=work.@id@_seeds maxclusters=2 maxiter=10
    out=work.@id@_clusters noprint;
    var x;
run;
proc sql noprint;
    select cats(n,':',center) into :mcp_observed separated by '~'
    from (select count(*) as n, mean(x) as center from work.@id@_clusters group by cluster)
    order by center;
quit;
SAS
});

$family->('sql_left_range_join_overlap_and_gaps', $sql, sub {
    my ($shape, $v) = @_;
    my @ranges = ([$v, $v+3+$shape], [$v+3, $v+6]);
    my @points = ($v-1, $v, $v+3, $v+6, $v+7);
    my @expected;
    for my $i (0..$#points) {
        my @hits = grep { $points[$i] >= $ranges[$_][0] && $points[$i] <= $ranges[$_][1] } 0..$#ranges;
        push @expected, @hits ? map { "$points[$i]:".($_+1) } @hits : "$points[$i]:0";
    }
    my $setup = table('points','',map { "pos=$_" } @points)
        . table('ranges','',map { "band=".($_+1)."; lo=$ranges[$_][0]; hi=$ranges[$_][1]" } 0..$#ranges);
    return ('Preserve unmatched points and duplicate rows for overlapping closed intervals', $setup . <<'SAS', join('~',@expected));
proc sql noprint;
    select cats(p.pos,':',coalesce(r.band,0)) into :mcp_observed separated by '~'
    from work.@id@_points p left join work.@id@_ranges r
    on p.pos between r.lo and r.hi order by p.pos,r.band;
quit;
SAS
});

$family->('sql_correlated_competition_ranks_with_ties', $sql, sub {
    my ($shape, $v) = @_;
    my @scores = @{[[3,1,3,4,2], [2,2,2,4,4], [1,1,2,2,3], [3,4,1,5,2]]->[$shape]};
    my @rows = map { "id=".($_+1)."; score=".($v*10+$scores[$_]) } 0..$#scores;
    my $expected = join '~', map {
        my $id = $_+1;
        my $score = $scores[$_];
        my $rank = 1 + grep { $_ > $score } @scores;
        "$id:$rank";
    } 0..$#scores;
    return ('Rank scores by the number of strictly better rows, preserving ties',
        table('input','',@rows) . <<'SAS' . collect('ranks',q{cats(id,':',rank)},'id'), $expected);
proc sql;
    create table work.@id@_ranks as
    select a.id, (select count(*)+1 from work.@id@_input b where b.score>a.score) as rank
    from work.@id@_input a;
quit;
SAS
});

$family->('surveymeans_weighted_total_and_mean', $statistics, sub {
    my ($shape, $v) = @_;
    my @values = ($v, $v+4, 2*$v+$shape, 2*$v+6);
    my @weights = ($shape+1, 2, $v+1, 3);
    my @rows = map { "value=$values[$_]; w=$weights[$_]" } 0..$#values;
    my $total = sum(map { $values[$_]*$weights[$_] } 0..$#values);
    my $expected = "$total:".int(10000*$total/sum(@weights)+.5);
    return ('Verify a survey weighted total and normalized mean',
        table('input','',@rows) . <<'SAS' . collect('stats',q{cats(round(sum),':',round(10000*mean))},'varname'), $expected);
ods output Statistics=work.@id@_stats;
proc surveymeans data=work.@id@_input sum mean;
    var value;
    weight w;
run;
ods output close;
SAS
});

$family->('plan_randomized_complete_blocks', 'SAS Survival Analysis Techniques for Medical Research, Second Edition', sub {
    my ($shape, $v) = @_;
    my $blocks = $shape+2;
    my $treatments = $v+2;
    my $seed = 450+$v;
    my $expected = join '~', map { "$_:$treatments:$treatments:1:$treatments" } 1..$blocks;
    return ('Verify that the randomized design contains every treatment once per block', <<"SAS", $expected);
proc plan seed=$seed;
    factors block=$blocks ordered treatment=$treatments random;
    output out=work.\@id\@_plan;
run;
quit;
proc sql noprint;
    select cats(block,':',count(*),':',count(distinct treatment),':',min(treatment),':',max(treatment))
    into :mcp_observed separated by '~'
    from work.\@id\@_plan group by block order by block;
quit;
SAS
});

die 'Expected 500 new online sample-inspired programs' unless @$cases == 500;
return $cases;
