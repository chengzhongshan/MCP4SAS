use strict;
use warnings;
use File::Basename qw(dirname);
use lib dirname(__FILE__);
use List::Util qw(sum);
use SAS_Sample_Cases qw(sample_catalog lit table collect assigned);

my ($cases, $family) = sample_catalog(3601);
my $external = 'Reading External Data Files Using SAS Examples Handbook';
my $base = 'Step-by-Step Programming with Base SAS Software';
my $combine = 'Combining and Modifying SAS Data Sets Examples, Version 6, First Edition';
my $functions = 'SAS Functions by Example';
my $formats = 'The Power of PROC FORMAT';
my $sql = 'The Essential PROC SQL Handbook for SAS Users';
my $handbook = 'A Handbook of Statistical Analyses Using SAS, Second Edition';
my $stats = 'Applied Statistics and the SAS Programming Language, Fourth Edition';

$family->('infile_firstobs_and_obs_bound_file_records', $external, sub {
    my ($shape,$v) = @_;
    my $first = $shape+2;
    my $last = $first+2;
    my @amount = map { $v*10+$_**2 } 1..7;
    my $records = join "\n", map { '    put "'.($_+1)." $amount[$_]\";" } 0..$#amount;
    my $expected = join '~', map { "$_:".$amount[$_-1] } $first-1..$last-1;
    return ('Skip the header and read only the selected physical file records',
        <<"SAS" . collect('result',q{cats(id,':',amount)},'id'), $expected);
filename \@id\@ temp;
data _null_;
    file \@id\@;
    put 'id amount';
$records
    put 'end of records';
run;
data work.\@id\@_result;
    infile \@id\@ firstobs=$first obs=$last;
    input id amount;
run;
filename \@id\@ clear;
SAS
});

$family->('input_double_trailing_hold_packs_multiple_rows', $stats, sub {
    my ($shape,$v) = @_;
    my @first = map { [$_,5*$v+$_] } 1..(2+$shape);
    my @second = map { [10+$_,7*$v+$_] } 1..2;
    my @lines = map { join ' ', map { @$_ } @$_ } (\@first,\@second);
    my $expected = join '~', map { join ':', @$_ } (@first,@second);
    return ('Read a variable number of packed observations from each input line',
        <<"SAS" . collect('packed',q{cats(id,':',amount)},'id'), $expected);
data work.\@id\@_packed;
    input id amount \@\@;
    datalines;
$lines[0]
$lines[1]
;
run;
SAS
});

$family->('infile_expandtabs_aligns_fixed_width_columns', $external, sub {
    my ($shape,$v) = @_;
    my $tag = substr('ABCDEF',0,2+$shape);
    my $amount = 300+7*$v+$shape;
    return ('Expand a literal tab before using an absolute column pointer',
        <<"SAS" . collect('raw',q{cats(tag,':',amount)},'amount'), "$tag:$amount");
filename \@id\@ temp;
data _null_;
    file \@id\@;
    put '$tag' '09'x '$amount';
run;
data work.\@id\@_raw;
    infile \@id\@ expandtabs;
    input \@1 tag \$char8. \@9 amount 3.;
run;
filename \@id\@ clear;
SAS
});

$family->('set_rename_then_where_reads_filtered_rows', $combine, sub {
    my ($shape,$v) = @_;
    my @amount = ($v,$v+2,$v+4,$v+6);
    my $minimum = $v+2*$shape;
    my @rows = map { "record=".($_+1)."; gross=$amount[$_]; ignored=99" } 0..$#amount;
    my $expected = join '~', map { ($_+1).":$amount[$_]" } grep {$amount[$_] >= $minimum} 0..$#amount;
    return ('Filter a renamed source column while retaining the original record key',
        table('source','',@rows) . <<"SAS" . collect('filtered',q{cats(record,':',amount)},'record'), $expected);
data work.\@id\@_filtered;
    set work.\@id\@_source(keep=record gross rename=(gross=amount) where=(amount >= $minimum));
run;
SAS
});

$family->('datasets_nomiss_index_preserves_missing_source_rows',
    'The Complete Guide to SAS Indexes', sub {
    my ($shape,$v) = @_;
    my @keys = ($v,'.',10+$v,20+$v+$shape);
    my @rows = map { "key=$keys[$_]; amount=".($_+$shape+1) } 0..$#keys;
    return ('Create a NOMISS index and verify that missing keys remain in the dataset',
        table('input','',@rows) . <<'SAS', 'key:YES:4:1');
proc datasets lib=work nolist;
    modify @id@_input;
    index create key / nomiss;
quit;
proc sql noprint;
    select cats(lowcase(indxname),':',upcase(nomiss)) into :mcp_index trimmed
    from dictionary.indexes where libname='WORK' and memname=upcase('@id@_input');
    select cats(count(*),':',nmiss(key)) into :mcp_rows trimmed from work.@id@_input;
quit;
%let mcp_observed=&mcp_index:&mcp_rows;
SAS
});

$family->('datastep_view_emits_multiple_rows_per_record', $base, sub {
    my ($shape,$v) = @_;
    my @items = ([$v,$shape+1],[$v+8,2],[$v+20,1]);
    my @rows = map { "value=$_->[0]; copies=$_->[1]" } @items;
    my $expected = join '~', map { my ($value,$copies)=@$_; map {"$value:$_"} 1..$copies } @items;
    return ('Execute a stored DATA step view and verify its repeated output observations',
        table('input','',@rows) . <<'SAS', $expected);
data work.@id@_expanded / view=work.@id@_expanded;
    set work.@id@_input;
    do replica=1 to copies;
        output;
    end;
    keep value replica;
run;
proc sql noprint;
    select cats(value,':',replica) into :mcp_observed separated by '~'
    from work.@id@_expanded order by value,replica;
quit;
SAS
});

$family->('sql_into_numbered_macro_variable_range', $sql, sub {
    my ($shape,$v) = @_;
    my @rows = ("id=3; amount=".($v+20+$shape),"id=1; amount=$v","id=2; amount=".($v+10));
    my $expected = "$v:".($v+10).':'.($v+20+$shape).':sentinel:3';
    return ('Populate a numbered range while preserving its unused final macro variable',
        table('input','',@rows) . <<'SAS', $expected);
%let mcp_list4=sentinel;
proc sql noprint;
    select amount into :mcp_list1-:mcp_list4 from work.@id@_input order by id;
quit;
%let mcp_observed=&mcp_list1:&mcp_list2:&mcp_list3:&mcp_list4:&sqlobs;
SAS
});

$family->('sql_calculated_alias_filters_derived_net_amount', $sql, sub {
    my ($shape,$v) = @_;
    my @gross = ($v+10,$v+12,$v+20,$v+25);
    my @cost = (4,6+$shape,8+$shape,10);
    my $cut = $v+6;
    my @rows = map { 'id='.($_+1)."; gross=$gross[$_]; cost=$cost[$_]" } 0..$#gross;
    my @included = grep {$gross[$_]-$cost[$_] >= $cut} 0..$#gross;
    my $expected = join '~', map { ($_+1).':'.($gross[$_]-$cost[$_]) } @included;
    return ('Use a calculated SELECT alias within WHERE and keep values on the threshold',
        table('input','',@rows) . <<"SAS" . collect('net',q{cats(id,':',net)},'id'), $expected);
proc sql;
    create table work.\@id\@_net as
    select id, gross-cost as net from work.\@id\@_input
    where calculated net >= $cut;
quit;
SAS
});

$family->('invalue_character_informat_normalizes_case_before_lookup', $formats, sub {
    my ($shape,$v) = @_;
    my $site = ('west','Central','EaSt','remote')[$shape].$v;
    my $mapped = "R$shape$v";
    my $expected = "1:$mapped~2:OTHER";
    my $setup = table('input','length raw $16;', "id=1; raw='$site'", "id=2; raw='unknown$v'");
    my $canonical = uc $site;
    return ('Map mixed-case text through a character informat with UPCASE and OTHER',
        $setup . <<"SAS" . collect('mapped',q{cats(id,':',code)},'id'), $expected);
proc format;
    invalue \$\@id\@site (upcase) '$canonical'='$mapped' other='OTHER';
run;
data work.\@id\@_mapped;
    set work.\@id\@_input;
    length code \$12;
    code=input(raw,\$\@id\@site.);
run;
SAS
});

$family->('special_missing_informat_codes_and_aggregate_arithmetic', $formats, sub {
    my ($shape,$v) = @_;
    my $other = 2*$v+$shape;
    my @records = ("miss","withdrawn","$v","$other");
    my @rows = map { "id=".($_+1)."; raw=".lit($records[$_]) } 0..$#records;
    my $expected = "A:Z:2:".($v+$other);
    return ('Keep distinct special missing codes while excluding both from SUM',
        table('input','length raw $12;',@rows) . <<'SAS', $expected);
proc format;
    invalue @id@miss 'miss'=.A 'withdrawn'=.Z other=[best12.];
run;
data work.@id@_values;
    set work.@id@_input;
    value=input(raw,@id@miss.);
run;
proc sql noprint;
    select put(value,best12.) into :mcp_codes separated by ':'
        from work.@id@_values where missing(value) order by id;
    select cats(nmiss(value),':',sum(value))
        into :mcp_summary trimmed from work.@id@_values;
quit;
%let mcp_observed=&mcp_codes:&mcp_summary;
SAS
});

$family->('nested_by_flags_cascade_at_parent_boundaries', $combine, sub {
    my ($shape,$v) = @_;
    my @groups = ([1,1],[1,2],[1,2],[2,2],[2,2],[2,2+$shape]);
    my @rows;
    my @expected;
    for my $i (0..$#groups) {
        my ($major,$minor)=@{$groups[$i]};
        my $new_major = $i==0 || $major!=$groups[$i-1][0];
        my $new_minor = $new_major || $minor!=$groups[$i-1][1];
        my $end_major = $i==$#groups || $major!=$groups[$i+1][0];
        my $end_minor = $end_major || $minor!=$groups[$i+1][1];
        push @rows,"major=$major; minor=$minor; value=".($v+$i);
        push @expected, ($v+$i).':'.join('',map {$_?1:0} ($new_major,$new_minor,$end_major,$end_minor));
    }
    return ('Verify how FIRST and LAST flags cascade when the parent group changes',
        table('input','',@rows) . <<'SAS' . collect('flags',q{cats(value,':',flags)},'value'), join('~',@expected));
data work.@id@_flags;
    set work.@id@_input;
    by major minor;
    length flags $4;
    flags=cats(first.major,first.minor,last.major,last.minor);
run;
SAS
});

$family->('call_missing_resets_retained_character_array_by_group', $base, sub {
    my ($shape,$v) = @_;
    my $slot = $shape%2+1;
    my $other = 3-$slot;
    my @rows = ("grp=1; slot=$slot; token='L$v'", "grp=1; slot=$other; token='R$v'",
        "grp=2; slot=$other; token='S$v'", "grp=2; slot=$other; token='T$v'");
    my @first = $slot==1 ? ("L$v","R$v") : ("R$v","L$v");
    my @second = $other==1 ? ("T$v",'-') : ('-',"T$v");
    my $expected = '1:'.join(':',@first).'~2:'.join(':',@second);
    my @third = $slot==1 ? ("U$v",'-') : ('-',"U$v");
    if ($shape>=2) {
        push @rows, "grp=3; slot=$slot; token='U$v'";
        $expected .= '~3:'.join(':',@third);
    }
    return ('Clear retained character cells at each group boundary before recording the final state',
        table('input','length token $8;',@rows) . <<"SAS" . collect('state','result','grp'), $expected);
data work.\@id\@_state;
    set work.\@id\@_input;
    by grp;
    array labels[2] \$8 _temporary_;
    length result \$30;
    if first.grp then call missing(of labels[*]);
    labels[slot]=token;
    if last.grp then do;
        result=cats(grp,':',coalescec(labels[1],'-'),':',coalescec(labels[2],'-'));
        output;
    end;
run;
SAS
});

$family->('expand_lag_two_differences_on_daily_grid',
    'Forecasting Examples for Business and Economics Using SAS', sub {
    my ($shape,$v) = @_;
    my @vals = map { $v*$_ + $shape*$_**2 } 0..(5+$shape);
    my $origin = 50+$v;
    my @rows = map { "day=".($origin+$_)."; value=$vals[$_]" } 0..$#vals;
    my $expected = join '~', map { ($origin+$_).':'.($vals[$_]-$vals[$_-2]) } 2..$#vals;
    my $first = $origin+2;
    return ('Check the two-period differences computed on a complete daily grid',
        table('input','format day date9.;',@rows) . <<"SAS", $expected);
proc expand data=work.\@id\@_input out=work.\@id\@_diff from=day to=day method=none;
    id day;
    convert value=delta / transformout=(dif 2);
run;
proc sql noprint;
    select cats(put(day,best12.),':',delta) into :mcp_observed separated by '~'
    from work.\@id\@_diff where day >= $first order by day;
quit;
SAS
});

$family->('summary_vardef_divisor_n_and_df', $stats, sub {
    my ($shape,$v) = @_;
    my @values = map { $v+$_**2 } 1..$shape+3;
    my $n = @values;
    my $mean = sum(@values)/$n;
    my $css = sum(map { ($_-$mean)**2 } @values);
    my $expected = int(10000*$css/$n+.5).':'.int(10000*$css/($n-1)+.5);
    return ('Verify both population and sample variance divisors for the same observations',
        table('input','',map {"value=$_"} @values) . <<'SAS', $expected);
proc summary data=work.@id@_input vardef=n;
    var value;
    output out=work.@id@_population var=variance;
run;
proc summary data=work.@id@_input vardef=df;
    var value;
    output out=work.@id@_sample var=variance;
run;
proc sql noprint;
    select cats(round(p.variance*10000),':',round(s.variance*10000)) into :mcp_observed trimmed
    from work.@id@_population p, work.@id@_sample s;
quit;
SAS
});

$family->('univariate_frequency_median_from_replicated_values', $handbook, sub {
    my ($shape,$v) = @_;
    my @values = ($v, $v+3, $v+10, $v+20);
    my @counts = @{[[4,1,1,1],[2,2,2,2],[1,2,4,1],[1,1,2,4]]->[$shape]};
    my @expanded = map { ($values[$_]) x $counts[$_] } 0..$#values;
    my $median = ($expanded[int($#expanded/2)]+$expanded[int(@expanded/2)])/2;
    my @rows = map { "value=$values[$_]; copies=$counts[$_]" } 0..$#values;
    return ('Verify the median of observations represented by frequency counts',
        table('input','',reverse @rows) . <<'SAS' . collect('out',q{cats(num,':',2*med)},'num'), scalar(@expanded).':'.(2*$median));
proc univariate data=work.@id@_input noprint;
    var value;
    freq copies;
    output out=work.@id@_out n=num median=med;
run;
SAS
});

$family->('ttest_satterthwaite_unequal_variance_degrees_of_freedom',
    'A Step-by-Step Approach to Using SAS for Univariate and Multivariate Statistics, Second Edition', sub {
    my ($shape,$v) = @_;
    my @left = map { $v+$_ } (0,2,4,6);
    my @right = map { $v+8+$_+2*$shape } (1,4,9,15,23);
    my $mean_a=sum(@left)/@left;
    my $mean_b=sum(@right)/@right;
    my $a=sum(map {($_-$mean_a)**2} @left)/(@left*(@left-1));
    my $b=sum(map {($_-$mean_b)**2} @right)/(@right*(@right-1));
    my $df=($a+$b)**2/($a**2/(@left-1)+$b**2/(@right-1));
    my $t=($mean_a-$mean_b)/sqrt($a+$b);
    my @rows=((map {"grp=1; value=$_"} @left),(map {"grp=2; value=$_"} @right));
    my $expected=int(10000*$df+.5).':'.(-int(-10000*$t+.5));
    return ('Verify the unequal-variance t statistic and its fractional degrees of freedom',
        table('input','',@rows) . <<'SAS', $expected);
ods output TTests=work.@id@_ttest;
proc ttest data=work.@id@_input;
    class grp;
    var value;
run;
ods output close;
proc sql noprint;
    select cats(round(10000*df),':',round(10000*tvalue)) into :mcp_observed trimmed
    from work.@id@_ttest where upcase(method)='SATTERTHWAITE';
quit;
SAS
});

$family->('corr_kendall_tau_b_pair_counts_with_ties', $stats, sub {
    my ($shape,$v) = @_;
    my @x=(1,1,2,3,4,4,6);
    my @y=@{[[2,1,2,3,5,4,5],[7,7,6,6,4,3,1],
        [2,2,1,5,5,7,4],[1,2,4,2,4,4,8]]->[$shape]};
    my ($balance,$different_x,$different_y) = (0,0,0);
    for my $i (0..$#x-1) {
        for my $j ($i+1..$#x) {
            my ($a,$b)=($x[$i]<=>$x[$j],$y[$i]<=>$y[$j]);
            $different_x++ if $a;
            $different_y++ if $b;
            $balance += $a*$b;
        }
    }
    my $tau=$balance/sqrt($different_x*$different_y);
    my $expected=($tau<0?-1:1)*int(100000*abs($tau)+.5);
    my @rows=map {"x=".($v+$x[$_])."; y=$y[$_]"} 0..$#x;
    return ('Check Kendall tau-b by counting concordant, discordant, and tied pairs',
        table('input','',@rows) . <<'SAS', $expected);
proc corr data=work.@id@_input kendall outk=work.@id@_corr noprint;
    var x y;
run;
proc sql noprint;
    select round(100000*y) into :mcp_observed trimmed from work.@id@_corr
    where upcase(_type_)='CORR' and upcase(_name_)='X';
quit;
SAS
});

$family->('freq_mcnemar_statistic_uses_discordant_pairs',
    'Categorical Data Analysis Using the SAS System', sub {
    my ($shape,$v) = @_;
    my ($a,$b,$c,$d)=(10+$v,3+$shape,7+$v,14+$shape);
    my $expected=int(10000*($b-$c)**2/($b+$c)+.5);
    my $setup=table('input','',"a=1; b=1; n=$a","a=1; b=2; n=$b","a=2; b=1; n=$c","a=2; b=2; n=$d");
    return ('Verify the paired binary McNemar statistic from the two discordant counts',
        $setup . <<'SAS', $expected);
ods output McNemarsTest=work.@id@_test;
proc freq data=work.@id@_input;
    tables a*b / agree;
    weight n;
run;
ods output close;
proc sql noprint;
    select round(10000*chisquare) into :mcp_observed trimmed from work.@id@_test;
quit;
SAS
});

$family->('surveymeans_stratified_taylor_standard_error',
    'Your Guide to Survey Research Using the SAS System', sub {
    my ($shape,$v) = @_;
    my @groups = ([$v,$v+1,$v+4],[$v+10,$v+13+$shape,$v+16,$v+24+$shape]);
    my @rows;
    my ($n,$sum_x,$sum_variance)=(0,0,0);
    for my $i (0..$#groups) {
        my @x=@{$groups[$i]};
        my $mean=sum(@x)/@x;
        $n+=@x;
        $sum_x+=sum(@x);
        $sum_variance+=@x*sum(map { ($_-$mean)**2 } @x)/(@x-1);
        push @rows,map {"grp=$i; value=$_"} @x;
    }
    my $expected=int(10000*$sum_x/$n+.5).':'.int(10000*sqrt($sum_variance)/$n+.5);
    return ('Check the stratified mean and its Taylor linearization standard error',
        table('input','',@rows) . <<'SAS' . collect('stats',q{cats(round(10000*mean),':',round(10000*stderr))},'varname'), $expected);
ods output Statistics=work.@id@_stats;
proc surveymeans data=work.@id@_input mean stderr;
    strata grp;
    var value;
run;
ods output close;
SAS
});

$family->('regression_cooks_distance_from_leverage_and_error',
    'Regression and ANOVA  An Integrated Approach Using SAS Software', sub {
    my ($shape,$v) = @_;
    my @x=(-3,-2,-1,1,2,3);
    my @y=map { $v+2*$_+($shape+1)*$_**2 + ($_==3 ? $v+1 : 0) } @x;
    my $mean=sum(@y)/@y;
    my $sxx=sum(map { $_**2 } @x);
    my $slope=sum(map {$x[$_]*$y[$_]} 0..$#x)/$sxx;
    my @error=map {$y[$_]-$mean-$slope*$x[$_]} 0..$#x;
    my $mse=sum(map {$_**2} @error)/(@x-2);
    my @expected;
    for my $i (0..$#x) {
        my $h=1/@x+$x[$i]**2/$sxx;
        push @expected,int(10000*$error[$i]**2*$h/(2*$mse*(1-$h)**2)+.5);
    }
    my @rows=map {"x=$x[$_]; y=$y[$_]"} 0..$#x;
    return ('Verify Cook distance against independent residual and leverage calculations',
        table('input','',@rows) . <<'SAS' . collect('fit','round(10000*cook)','x'), join('~',@expected));
proc reg data=work.@id@_input noprint;
    model y=x;
    output out=work.@id@_fit cookd=cook;
quit;
SAS
});

$family->('glm_estimate_unbalanced_average_of_two_cells',
    'Multiple Comparisons and Multiple Tests Using SAS', sub {
    my ($shape,$v) = @_;
    my @means=(10+$v,20+2*$v,28+2*$shape+$v);
    my @sizes=(3,4,5+$shape);
    my @rows;
    for my $i (0..$#means) {
        push @rows, map {"grp=$i; value=".($means[$i]+2*$_-$sizes[$i]-1)} 1..$sizes[$i];
    }
    my $expected=($means[1]+$means[2])-2*$means[0];
    return ('Check the estimate comparing a baseline to the equally weighted mean of two other cells',
        table('input','',@rows) . <<'SAS' . collect('estimate','round(2*estimate)','estimate'), $expected);
ods output Estimates=work.@id@_estimate;
proc glm data=work.@id@_input;
    class grp;
    model value=grp;
    estimate 'Average versus baseline' grp -2 1 1 / divisor=2;
quit;
ods output close;
SAS
});

$family->('mixed_compound_symmetry_paired_time_effect',
    'SAS for Mixed Models, Second Edition', sub {
    my ($shape,$v) = @_;
    my $n=$shape+3;
    my ($cs,$residual)=(2+$shape,4+$v);
    my (@rows,@average);
    my @delta=map { $v+2*$_-$n-1 } 1..$n;
    for my $i (0..$#delta) {
        my $baseline=10+3*$i;
        push @average,$baseline+$delta[$i]/2;
        push @rows,"id=$i; visit=0; value=$baseline",
            "id=$i; visit=1; value=".($baseline+$delta[$i]);
    }
    # Pair means and differences diagonalize the repeated-measures covariance.
    # SAS estimates the common REML scale while preserving the covariance ratio.
    my $mean_average=sum(@average)/$n;
    my $weighted_sse=sum(map {($_-$mean_average)**2} @average)/($cs+$residual/2)
        + sum(map {($_-$v)**2} @delta)/(2*$residual);
    my $scale=$weighted_sse/(2*$n-2);
    my $expected="$v:".int(10000*sqrt(2*$residual*$scale/$n)+.5);
    return ('Verify the paired time effect and REML standard error under a held covariance ratio',
        table('input','',@rows) . <<"SAS", $expected);
ods output SolutionF=work.\@id\@_solution;
proc mixed data=work.\@id\@_input;
    class id;
    model value=visit / solution;
    repeated / subject=id type=cs;
    parms ($cs) ($residual) / hold=1,2;
run;
ods output close;
proc sql noprint;
    select cats(round(estimate),':',round(10000*stderr)) into :mcp_observed trimmed
    from work.\@id\@_solution where upcase(effect)='VISIT';
quit;
SAS
});

$family->('standard_target_mean_and_sd_with_missing_replacement',
    'Statistical Analysis of Medical Data Using SAS', sub {
    my ($shape,$v) = @_;
    my $mean=$v+6;
    my $scale=$shape+2;
    my $halfwidth=2*$v+$shape+1;
    my @rows=("id=1; value=".($mean-$halfwidth),"id=2; value=.",
        "id=3; value=".($mean+$halfwidth));
    # With the center imputed, the sample SD of three symmetric values is the halfwidth.
    my $expected=join '~',map {10000*$_} ($mean-$scale,$mean,$mean+$scale);
    return ('Scale the observed values and replace the missing value with the target mean',
        table('input','',@rows) . <<"SAS" . collect('scaled','round(10000*value)','id'), $expected);
proc standard data=work.\@id\@_input mean=$mean std=$scale replace out=work.\@id\@_scaled;
    var value;
run;
SAS
});

$family->('tabulate_row_percent_uses_row_specific_denominators',
    'PROC TABULATE by Example', sub {
    my ($shape,$v) = @_;
    my @weights=([$v+1,2+$shape],[5+$v,1]);
    my @rows;
    my @expected;
    for my $i (0..$#weights) {
        my $total=sum(@{$weights[$i]});
        for my $j (0..$#{$weights[$i]}) {
            my $n=$weights[$i][$j];
            push @rows,"grp=$i; flag=$j; weight=$n";
            push @expected, "$i:$j:".int(10000*$n/$total+.5);
        }
    }
    return ('Verify that each table row divides its cell counts by its own group total',
        table('input','',@rows) . <<'SAS', join('~',@expected));
proc tabulate data=work.@id@_input out=work.@id@_tab;
    class grp flag;
    freq weight;
    table grp, flag*rowpctn;
run;
proc sql noprint;
    select name into :mcp_percent_column trimmed from dictionary.columns
    where libname='WORK' and memname=upcase('@id@_tab') and index(upcase(name),'PCTN')>0;
    select cats(grp,':',flag,':',round(100*&mcp_percent_column))
        into :mcp_observed separated by '~' from work.@id@_tab order by grp,flag;
quit;
SAS
});

$family->('propcase_respects_custom_word_delimiters', $functions, sub {
    my ($shape,$v) = @_;
    my @inputs=('aLPHa/bETA','mIXed-gAMMa','aLPHa.bETA-gAMMa','aLPHa/gAMMa.bETA');
    my @separators=('/','-','.-','/.');
    my $input=$inputs[$shape].$v;
    my $separator=$separators[$shape];
    my $expected=ucfirst lc $input;
    $expected =~ s/([\Q$separator\E])([a-z])/$1.uc($2)/ge;
    return ('Title-case selected word boundaries using an explicit delimiter list',
        assigned('propcase('.lit($input).','.lit($separator).')'), $expected);
});

die 'Expected 500 original SAS book-inspired programs' unless @$cases==500;
return $cases;
