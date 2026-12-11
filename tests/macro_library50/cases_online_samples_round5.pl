use strict;
use warnings;
use File::Basename qw(dirname);
use lib dirname(__FILE__);
use List::Util qw(max min sum);
use POSIX qw(erf);
use SAS_Sample_Cases qw(sample_catalog lit table collect assigned);

my ($cases, $family) = sample_catalog(2601);
my $functions = 'SAS Functions by Example';
my $macro = "Carpenter's Complete Guide to the SAS Macro Language, Second Edition";
my $combine = 'Combining and Modifying SAS Data Sets Examples, Version 6, First Edition';
my $clean = "Cody's Data Cleaning Techniques Using SAS Software";
my $clinical = 'Analysis of Clinical Trials Using SAS A Practical Guide';
my $sql = "SAS SQL Procedure User's Guide, Version 8";
my $stats = 'Applied Statistics and the SAS Programming Language, Fourth Edition';
my $regression = 'Regression and ANOVA  An Integrated Approach Using SAS Software';

$family->('symget_row_driven_macro_variable_names', $macro, sub {
    my ($shape, $v) = @_;
    my @key_orders = ([qw(A C B)], [qw(C A A)], [qw(B C B)], [qw(B A C)]);
    my %values = (A=>"dose & $v", B=>"%text,$v", C=>"week $v");
    my @order = @{$key_orders[$shape]};
    my @rows = map { "seq=".($_+1)."; key='$order[$_]'" } 0..$#order;
    my $setup = join '', map { "%let \@id\@_$_=%nrstr($values{$_});\n" } sort keys %values;
    my $expected = join '~', map { "$_:$values{$_}" } @order;
    return ('Retrieve masked macro values using variable names computed per observation',
        $setup . table('keys','length key $1;',@rows) . <<'SAS' .
data work.@id@_values;
    set work.@id@_keys;
    length val $30;
    val=symget(cats('@id@_',key));
run;
SAS
        collect('values',q{cats(key,':',val)},'seq'), $expected);
});

$family->('prxsubstr_start_and_length_of_first_match',
    'In the Know...SAS Tips and Techniques From Around the Globe, Second Edition', sub {
    my ($shape, $v) = @_;
    my @prefix = ('start=', 'prefix ~ ', 'tag:% ', 'miss: ');
    my $candidate = $shape == 3 ? "r$v/" : 'r'.($v+10**($shape+1)).'/';
    my $text = $prefix[$shape].$candidate.($shape == 3 ? ' end' : ' r90/');
    my ($start,$length) = $text =~ /r[0-9]{2,}\// ? ($-[0]+1,$+[0]-$-[0]) : (0,0);
    my $setup = table('input','length text $40;','text='.lit($text));
    return ('Locate the first regex match without changing the text', $setup . <<'SAS', "$start:$length");
data _null_;
    set work.@id@_input;
    pattern=prxparse('/r[0-9]{2,}\//');
    call prxsubstr(pattern,text,start,len);
    call symputx('mcp_observed',cats(start,':',len),'G');
run;
SAS
});

$family->('character_width_versus_logical_length', $functions, sub {
    my ($shape, $v) = @_;
    my $width = 10+$v;
    my @values = ("A$v  ", " A$v ", ' ', "A $v Z");
    my $value = $values[$shape];
    (my $without_padding = $value) =~ s/ +\z//;
    my $len = length $without_padding;
    my $expected = join ':', $width,$len,max(1,$len);
    return ('Distinguish allocated width, logical length, and the blank minimum',
        table('input',"length text \$$width;",'text='.lit($value)) . <<'SAS', $expected);
data _null_;
    set work.@id@_input;
    call symputx('mcp_observed',cats(lengthc(text),':',lengthn(text),':',length(text)),'G');
run;
SAS
});

$family->('indexed_set_unique_repeated_hit_and_miss', $combine, sub {
    my ($shape, $v) = @_;
    my ($low,$high,$not_found) = ($v,10+$v,30+$v);
    my @orders = ([$low,$low,$not_found,$high], [$not_found,$high,$high,$low],
        [$low,$not_found,$low,$not_found], [$high,$low,$high,$low]);
    my @requested = @{$orders[$shape]};
    my %prices = ($low=>3*$v,$high=>4*$v+$shape+1);
    my $expected = join '~', map { exists $prices{$_} ? "$_:1:$prices{$_}" : "$_:0:." } @requested;
    my $setup = table('master','',map { "key=$_; price=$prices{$_}" } ($low,$high))
        . table('request','',map { "key=$_" } @requested);
    return ('Repeat indexed reads and distinguish absent keys from stale values', $setup . <<'SAS' .
proc datasets library=work nolist;
    modify @id@_master;
    index create key / unique;
quit;
data work.@id@_result;
    set work.@id@_request;
    set work.@id@_master key=key / unique;
    found=(_iorc_=0);
    if not found then do;
        if _iorc_=%sysrc(_dsenom) then _error_=0;
        price=.;
    end;
    seq=_n_;
run;
SAS
        collect('result',q{cats(key,':',found,':',price)},'seq'), $expected);
});

$family->('by_group_masks_lag2_and_lag3_queues', $clean, sub {
    my ($shape, $v) = @_;
    my @rows;
    my @expected;
    for my $grp (1..2) {
        my @values = map { 100*$grp+10*$v+$_**2 } 1..($shape+$grp+2);
        for my $i (0..$#values) {
            push @rows, "grp=$grp; val=$values[$i]";
            push @expected, join ':', $grp,$values[$i],($i>=2 ? $values[$i-2] : '.'),($i>=3 ? $values[$i-3] : '.');
        }
    }
    return ('Keep both lag queues moving and mask values from an earlier group',
        table('input','',@rows) . <<'SAS' . collect('lagged',q{cats(grp,':',val,':',before2,':',before3)},'seq'), join('~',@expected));
data work.@id@_lagged;
    set work.@id@_input;
    by grp;
    if first.grp then pos=0;
    pos+1;
    before2=lag2(val);
    before3=lag3(val);
    if pos<=2 then before2=.;
    if pos<=3 then before3=.;
    seq=_n_;
run;
SAS
});

$family->('interleaved_set_order_and_input_flags', $clinical, sub {
    my ($shape, $v) = @_;
    my @left = ($v, $v+$shape, $v+4);
    my @right = ($v+1, $v+$shape+1, $v+4);
    my @combined = sort { $a->[0] <=> $b->[0] || $a->[1] <=> $b->[1] }
        ((map { [$_,1] } @left),(map { [$_,2] } @right));
    my $expected = join '~', map { join(':',@$_) } @combined;
    my $setup = table('left','',map { "key=$_" } @left) . table('right','',map { "key=$_" } @right);
    return ('Interleave two sorted inputs and verify which input supplied each row',
        $setup . <<'SAS' . collect('result',q{cats(key,':',origin)},'seq'), $expected);
data work.@id@_result;
    set work.@id@_left(in=left) work.@id@_right(in=right);
    by key;
    origin=left+2*right;
    seq=_n_;
run;
SAS
});

$family->('sql_intersect_and_except_all_multiplicities', $sql, sub {
    my ($shape, $v) = @_;
    my @left = ($v,($v+1) x (1+$shape),($v+2) x 2,$v+3);
    my @right = (($v+1) x 2,($v+2) x (1+$shape),$v+4);
    my (%left,%right);
    ++$left{$_} for @left;
    ++$right{$_} for @right;
    my $op = $shape%2 ? 'intersect all' : 'except all';
    my @expected = map {
        my $n = $shape%2 ? min($left{$_},$right{$_}//0) : max(0,$left{$_}-($right{$_}//0));
        ($_) x $n;
    } sort {$a<=>$b} keys %left;
    my $setup = table('left','',map { "key=$_" } @left) . table('right','',map { "key=$_" } @right);
    return ('Check duplicate multiplicities in SQL multiset intersection and difference',
        $setup . <<"SAS" . collect('set_result','key','key'), join('~',@expected));
proc sql;
    create table work.\@id\@_set_result as
    select key from work.\@id\@_left
    $op
    select key from work.\@id\@_right;
quit;
SAS
});

$family->('sql_view_recomputes_after_source_update', $sql, sub {
    my ($shape, $v) = @_;
    my $cut = $v+$shape+2;
    my $low = $cut-1;
    my $high = $cut+1;
    my $incoming = $cut+$v;
    my $changed = $cut+2;
    my $expected = "1:$high~3:".($high+$incoming+$changed);
    return ('Read a view before and after an UPDATE and INSERT in its underlying table',
        table('source','',"id=1; amount=$low","id=2; amount=$high") . <<"SAS", $expected);
proc sql noprint;
    create view work.\@id\@_filtered as
        select amount from work.\@id\@_source where amount >= $cut;
    select cats(count(*),':',sum(amount)) into :mcp_before trimmed from work.\@id\@_filtered;
    update work.\@id\@_source set amount=$changed where id=1;
    insert into work.\@id\@_source values(3,$incoming);
    select cats(count(*),':',sum(amount)) into :mcp_after trimmed from work.\@id\@_filtered;
quit;
%let mcp_observed=&mcp_before~&mcp_after;
SAS
});

$family->('sql_alter_add_modify_drop_descriptors', 'PROC SQL Beyond the Basics Using SAS', sub {
    my ($shape, $v) = @_;
    my $width = 10+$shape;
    my $label = "Updated score $v";
    my $expected = "score:8:$label~tag:$width:Tag $v";
    return ('Check descriptors after adding, relabeling, and dropping columns in SQL',
        table('input','',"discard=$shape; score=$v") . <<"SAS", $expected);
proc sql noprint;
    alter table work.\@id\@_input
        add tag char($width) label='Tag $v'
        modify score label='$label'
        drop discard;
    select cats(name,':',length,':',label) into :mcp_observed separated by '~'
    from dictionary.columns
    where libname='WORK' and memname=upcase('\@id\@_input') order by name;
quit;
SAS
});

$family->('format_cntlout_select_named_format', 'The Power of PROC FORMAT', sub {
    my ($shape, $v) = @_;
    my ($a,$b) = ($v, $v+$shape+2);
    my $expected = "$a:First $v~$b:Second $v";
    return ('Export only the selected format and verify its two range labels', <<"SAS", $expected);
proc format library=work;
    value \@id\@good $a='First $v' $b='Second $v';
    value \@id\@skip $b='Unused $v';
run;
proc format library=work cntlout=work.\@id\@_formats;
    select \@id\@good;
run;
proc sql noprint;
    select cats(start,':',label) into :mcp_observed separated by '~'
    from work.\@id\@_formats order by input(start,best12.);
quit;
SAS
});

$family->('freq_weighted_expected_cell_counts', 'Categorical Data Analysis Using the SAS System', sub {
    my ($shape, $v) = @_;
    my @weights = (2+$v,4+$shape,6+2*$v,8-$shape);
    my @rows = map { 'r='.(1+int($_/2)).'; c='.(1+$_%2)."; w=$weights[$_]" } 0..3;
    my $n = sum(@weights);
    my @expected = map {
        my ($r,$c) = (int($_/2), $_%2);
        my $count = ($weights[2*$r]+$weights[2*$r+1])*($weights[$c]+$weights[$c+2])/$n;
        ($r+1).':'.($c+1).':'.int(10000*$count+.5)
    } 0..3;
    return ('Check expected counts against row and column margins in a weighted table',
        table('input','',@rows) . <<'SAS', join('~',@expected));
ods output CrossTabFreqs=work.@id@_tabs;
proc freq data=work.@id@_input;
    tables r*c / expected;
    weight w;
run;
ods output close;
proc sql noprint;
    select cats(r,':',c,':',round(expected*10000)) into :mcp_observed separated by '~'
    from work.@id@_tabs where not missing(r) and not missing(c) order by r,c;
quit;
SAS
});

$family->('corr_partial_adjusts_for_numeric_confounder', $stats, sub {
    my ($shape, $v) = @_;
    my @a = (-3,-1,1,3);
    my @b = map { ($shape+1)*$a[$_]+(-1,1,1,-1)[$_]*$v } 0..$#a;
    my @rows;
    for my $z (-1,1) {
        push @rows, map { "z=$z; x=".($a[$_]+$v*$z).'; y='.($b[$_]-4*$z) } 0..$#a;
    }
    my $r = sum(map {$a[$_]*$b[$_]} 0..$#a) /
        sqrt(sum(map {$_**2} @a)*sum(map {$_**2} @b));
    return ('Estimate partial correlation after removing a known group effect',
        table('input','',@rows) . <<'SAS', int(100000*$r+.5));
proc corr data=work.@id@_input outp=work.@id@_corr noprint;
    var x y;
    partial z;
run;
proc sql noprint;
    select round(y*100000) into :mcp_observed trimmed
    from work.@id@_corr where upcase(_type_)='CORR' and upcase(_name_)='X';
quit;
SAS
});

$family->('princomp_covariance_eigenvalues_with_orthogonal_axes',
    'Applied Multivariate Statistics with SAS Software, Second Edition', sub {
    my ($shape, $v) = @_;
    my ($small,$middle,$large) = ($v,$v+$shape+1,2*$v+$shape+2);
    my ($a,$b,$c) = ($large,$middle,$small);
    my @rows = ("x=$a; y=0; z=0","x=-$a; y=0; z=0","x=0; y=$b; z=0",
        "x=0; y=-$b; z=0","x=0; y=0; z=$c","x=0; y=0; z=-$c");
    my $expected = join '~', map {4000*$_**2} ($a,$b,$c);
    return ('Check the covariance eigenvalues for three orthogonal directions',
        table('input','',@rows) . <<'SAS' . collect('eigen','round(eigenvalue*10000)','number'), $expected);
ods output Eigenvalues=work.@id@_eigen;
proc princomp data=work.@id@_input cov;
    var x y z;
run;
ods output close;
SAS
});

$family->('rank_blom_normal_scores_from_independent_cdf', $stats, sub {
    my ($shape, $v) = @_;
    my $n = 5+$shape;
    my @rows = map { "x=".($v*10+$_**2) } 1..$n;
    my @expected;
    for my $rank (1..$n) {
        my $p = ($rank-0.375)/($n+0.25);
        my ($lo,$hi) = (-6,6);
        for (1..45) {
            my $mid = ($lo+$hi)/2;
            my $cdf = (1+erf($mid/sqrt(2)))/2;
            if ($cdf<$p) { $lo=$mid } else { $hi=$mid }
        }
        my $z = ($lo+$hi)/2;
        push @expected, ($z < 0 ? -1 : 1)*int(abs($z)*10000+.5);
    }
    return ('Verify Blom plotting positions and normal scores in ascending rank order',
        table('input','',reverse @rows) . <<'SAS' . collect('ranks','round(score*10000)','x'), join('~',@expected));
proc rank data=work.@id@_input out=work.@id@_ranks normal=blom;
    var x;
    ranks score;
run;
SAS
});

$family->('univariate_trimmed_mean_removes_both_tails', $clean, sub {
    my ($shape, $v) = @_;
    my $trim = 1+$shape;
    my @values = sort {$a<=>$b} (map { $v+$_**2 } 1..12);
    my @kept = @values[$trim..$#values-$trim];
    my $expected = int(10000*sum(@kept)/@kept+.5);
    my $setup = table('input','',map { "value=$_" } reverse @values);
    return ('Verify trimmed means after removing the same number of values from both tails',
        $setup . <<"SAS" . collect('trimmed','round(mean*10000)','mean'), $expected);
ods output TrimmedMeans=work.\@id\@_trimmed;
proc univariate data=work.\@id\@_input trimmed=$trim;
    var value;
run;
ods output close;
SAS
});

$family->('summary_idgroup_selects_two_observations',
    'SAS Guide to Report Writing Examples, Second Edition', sub {
    my ($shape, $v) = @_;
    my @items = ([$v,20+$shape], [$v+10,18+$shape],
        [$v+20,20+$shape], [$v+30,30+2*$shape]);
    my @ordered = sort { $b->[1]<=>$a->[1] || $a->[0]<=>$b->[0] } @items;
    my @rows = map { "id=$_->[0]; score=$_->[1]" } @items;
    my $expected = join ':', $ordered[0][0],$ordered[1][0];
    return ('Retrieve the IDs of the top two rows and verify which tied row is selected',
        table('input','',@rows) . <<'SAS' . collect('summary',q{cats(picked_1,':',picked_2)},'_type_'), $expected);
proc summary data=work.@id@_input;
    var score;
    output out=work.@id@_summary idgroup(max(score) out[2](id)=picked);
run;
SAS
});

$family->('regression_outest_slope_standard_error', $regression, sub {
    my ($shape, $v) = @_;
    my @x = (-3,-2,-1,1,2,3);
    my @y = map { $v*$_ + ($shape+1)*$_**2 + 2 } @x;
    my $y_mean = sum(@y)/@y;
    my $sxx = sum(map {$_**2} @x);
    my $slope = sum(map {$x[$_]*$y[$_]} 0..$#x)/$sxx;
    my $sse = sum(map {($y[$_]-$y_mean-$slope*$x[$_])**2} 0..$#x);
    my $stderr = sqrt($sse/(@x-2)/$sxx);
    my @rows = map { "x=$x[$_]; y=$y[$_]" } 0..$#x;
    return ('Verify the slope standard error in the PROC REG parameter dataset',
        table('input','',@rows) . <<'SAS', int(100000*$stderr+.5));
proc reg data=work.@id@_input outest=work.@id@_est tableout noprint;
    model y=x;
quit;
proc sql noprint;
    select round(100000*x) into :mcp_observed trimmed from work.@id@_est where upcase(_type_)='STDERR';
quit;
SAS
});

$family->('genmod_poisson_exposure_offset_rates', 'Advanced Log-Linear Models Using SAS', sub {
    my ($shape, $v) = @_;
    my (@rows,@expected);
    for my $grp (1..2) {
        my @n = ($v+$grp,2*$v+$shape,2*$v+4*$grp,5+$shape);
        my @offset = (1+$grp,2+$shape,5+$grp,6+$v);
        push @rows, map { "grp=$grp; count=$n[$_]; exposure=$offset[$_]; logexp=log(exposure)" } 0..$#n;
        push @expected, "$grp:".int(10000*sum(@n)/sum(@offset)+.5);
    }
    return ('Check fitted Poisson rates from group totals and unequal exposure times',
        table('input','',@rows) . <<'SAS', join('~',@expected));
proc genmod data=work.@id@_input;
    class grp;
    model count=grp / dist=poisson link=log offset=logexp;
    output out=work.@id@_fit pred=predicted;
run;
proc sql noprint;
    select cats(grp,':',round(10000*mean(predicted/exposure))) into :mcp_observed separated by '~'
    from work.@id@_fit group by grp order by grp;
quit;
SAS
});

$family->('logistic_auc_counts_tied_pairs',
    'Logistic Regression Using SAS Theory and Application', sub {
    my ($shape, $v) = @_;
    my @cases_n = (1+$v,3+$v,5+$v+$shape,8+$v+$shape);
    my @controls = (9+$v+$shape,7+$v,4+$v,2+$v);
    my @rows;
    my $concordant = 0;
    for my $i (0..$#cases_n) {
        push @rows, "x=$i; outcome=1; n=$cases_n[$i]", "x=$i; outcome=0; n=$controls[$i]";
        $concordant += $cases_n[$i]*$controls[$i]/2;
        $concordant += $cases_n[$i]*$controls[$_] for 0..$i-1;
    }
    my $expected = int(1000*$concordant/(sum(@cases_n)*sum(@controls))+.5);
    return ('Verify logistic AUC against independently counted case-control pairs and ties',
        table('input','',@rows) . <<'SAS', $expected);
ods output Association=work.@id@_auc;
proc logistic data=work.@id@_input;
    model outcome(event='1')=x;
    freq n;
run;
ods output close;
proc sql noprint;
    select round(1000*nValue2) into :mcp_observed trimmed from work.@id@_auc where label2='c';
quit;
SAS
});

$family->('mixed_random_intercept_shrinkage_with_fixed_variances',
    'SAS for Mixed Models, Second Edition', sub {
    my ($shape, $v) = @_;
    my $n = $shape+3;
    my @centres = ($v,2*$v+4,3*$v+5);
    my $grand = sum(@centres)/@centres;
    my ($between,$within) = (2+$shape,3+$v);
    my $shrinkage = $between/($between+$within/$n);
    my (@rows,@expected);
    for my $i (0..$#centres) {
        my $grp = $i+1;
        push @rows, map { "grp=$grp; y=".($centres[$i]+2*$_-$n-1) } 1..$n;
        push @expected, "$grp:".int(10000*($grand+$shrinkage*($centres[$i]-$grand))+.5);
    }
    return ('Verify random-intercept predictions against the balanced-group shrinkage formula',
        table('input','',@rows) . <<"SAS", join('~',@expected));
proc mixed data=work.\@id\@_input;
    class grp;
    model y= / outp=work.\@id\@_pred;
    random intercept / subject=grp;
    parms ($between) ($within) / hold=1,2;
run;
proc sql noprint;
    select cats(grp,':',round(10000*mean(pred))) into :mcp_observed separated by '~'
    from work.\@id\@_pred group by grp order by grp;
quit;
SAS
});

$family->('phreg_baseline_nelson_aalen_with_ties', $clinical, sub {
    my ($shape, $v) = @_;
    my @events = (1+$shape,2,1,1+$v);
    my @censored = (1,$v,2,0);
    my $risk = sum(@events,@censored);
    my (@rows,@expected);
    my $hazard = 0;
    for my $i (0..$#events) {
        my $t = $v+$i;
        push @rows, (("time=$t; event=1") x $events[$i]), (("time=$t; event=0") x $censored[$i]);
        $hazard += $events[$i]/$risk;
        push @expected, "$t:".int(10000*$hazard+.5);
        $risk -= $events[$i]+$censored[$i];
    }
    return ('Compute the baseline cumulative hazard with tied events and censoring',
        table('input','',@rows) . <<'SAS', join('~',@expected));
proc phreg data=work.@id@_input;
    model time*event(0)= / ties=breslow;
    baseline out=work.@id@_base cumhaz=hazard / method=ch;
run;
proc sql noprint;
    select cats(time,':',round(10000*hazard)) into :mcp_observed separated by '~'
    from work.@id@_base where time>0 order by time;
quit;
SAS
});

$family->('report_missing_group_included_with_totals',
    "Carpenter's Complete Guide to the SAS REPORT Procedure", sub {
    my ($shape, $v) = @_;
    my @groups = ('B',' ','A',(' ') x $shape,'B');
    my (@rows,%sums);
    for my $i (0..$#groups) {
        my $amount = $v+$i;
        push @rows, "grp='$groups[$i]'; amount=$amount";
        $sums{$groups[$i]} += $amount;
    }
    my $expected = join '~', map { ($_ eq ' ' ? 'missing' : $_).":$sums{$_}" } sort keys %sums;
    return ('Include a blank group and verify report totals for every category',
        table('input','length grp $1;',@rows) . <<'SAS' .
proc report data=work.@id@_input nowd missing out=work.@id@_report;
    column grp amount;
    define grp / group;
    define amount / analysis sum;
run;
SAS
        collect('report',q{cats(coalescec(grp,'missing'),':',amount)},'grp'), $expected);
});

$family->('datasets_modify_rename_retains_assigned_attributes',
    'Step-by-Step Programming with Base SAS Software', sub {
    my ($shape, $v) = @_;
    my $width = 4+$shape;
    my $label = "New amount $v";
    return ('Rename a variable while preserving the newly assigned format, informat, and label',
        table('input','',"amount=$v") . <<"SAS", "total:Z$width.:COMMA8.:$label:$v");
proc datasets library=work nolist;
    modify \@id\@_input;
    label amount='$label';
    format amount z$width.;
    informat amount comma8.;
    rename amount=total;
quit;
data _null_;
    set work.\@id\@_input;
    call symputx('mcp_observed',cats(lowcase(vname(total)),':',upcase(vformat(total)),':',
        upcase(vinformat(total)),':',vlabel(total),':',put(total,best12.)),'G');
run;
SAS
});

$family->('input_backward_relative_column_pointer',
    'Reading External Data Files Using SAS Examples Handbook', sub {
    my ($shape, $v) = @_;
    my $start = 2+$shape;
    my ($first,$last)=(10+$v+$shape,30+2*$v);
    my $line = ('.' x ($start-1)).sprintf('%02d_%02d',$first,$last);
    return ('Read a field twice by moving the formatted input pointer backward',
        <<"SAS" . collect('record',q{cats(first,':',again,':',later)},'first'), "$first:$first:$last");
data work.\@id\@_record;
    input \@$start first 2. +(-2) again 2. +1 later 2.;
    datalines;
$line
;
run;
SAS
});

$family->('putn_runtime_format_selection', $macro, sub {
    my ($shape, $v) = @_;
    my $value = 23+7*$v;
    my @formats = qw(z4. hex4. binary8. best12.);
    my @expected = (sprintf('%04d',$value),sprintf('%04X',$value),sprintf('%08b',$value),$value);
    my $format = lit($formats[$shape]);
    return ('Select the output format at runtime and check four representations of the same integer',
        assigned("strip(putn($value,$format))"), $expected[$shape]);
});

die 'Expected 500 original SAS book-inspired programs' unless @$cases == 500;
return $cases;
