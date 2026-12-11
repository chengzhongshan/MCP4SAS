use strict;
use warnings;
use File::Basename qw(dirname);
use lib dirname(__FILE__);
use List::Util qw(sum);
use SAS_Sample_Cases qw(sample_catalog lit table collect assigned);

my ($cases, $family) = sample_catalog(1101);
my $combine = 'Combining and Modifying SAS Data Sets Examples, Version 6, First Edition';
my $tips = 'In the Know...SAS Tips and Techniques From Around the Globe, Second Edition';
my $power_format = 'The Power of PROC FORMAT';
my $statistics = 'A Handbook of Statistical Analyses Using SAS, Second Edition';
my $functions = 'SAS Functions by Example';
my $sql_book = 'The Essential PROC SQL Handbook for SAS Users';

# Compare both the number of observations and the number satisfying the oracle.
sub check_rows {
    my ($suffix, $condition) = @_;
    return <<"SAS";
proc sql noprint;
    select cats(count(*),':',sum(case when $condition then 1 else 0 end))
        into :mcp_observed trimmed from work.\@id\@_$suffix;
quit;
SAS
}

$family->('indexed_modify_replace_or_insert', $combine, sub {
    my ($shape,$v) = @_;
    my @targets = ([1,3], [2,4], [3,1], [4,2,4]);
    my %amount=(1=>$v,2=>2*$v);
    my @transactions;
    for my $i (0..$#{$targets[$shape]}) {
        my $id=$targets[$shape][$i];
        my $value=$v*10+$i+1;
        $amount{$id}=$value;
        push @transactions,"id=$id; incoming=$value";
    }
    my $setup=table('master','',"id=1; amount=$v","id=2; amount=".(2*$v)) . table('transactions','',@transactions);
    return ('Apply repeated or new keys through indexed MODIFY', $setup . <<'SAS' . collect('master',q{cats(id,':',amount)},'id'), join('~',map {"$_:$amount{$_}"} sort keys %amount));
proc datasets lib=work nolist;
    modify @id@_master;
    index create id / unique;
quit;
data work.@id@_master;
    set work.@id@_transactions;
    modify work.@id@_master key=id / unique;
    amount=incoming;
    if _iorc_=0 then replace;
    else if _iorc_=%sysrc(_dsenom) then do;
        _error_=0;
        output;
    end;
run;
SAS
});

$family->('named_integrity_constraints', $tips, sub {
    my ($shape,$v) = @_;
    my $lower=0+$shape;
    my $value=$lower+$v;
    my $setup=table('records','',"id=$v; amount=$value");
    return ('Register a required value, a range check, and a primary key', $setup . <<"SAS", '3:1');
proc datasets lib=work nolist;
    modify \@id\@_records;
    ic create c\@id\@a=not null(amount);
    ic create c\@id\@b=check(where=(amount >= $lower));
    ic create c\@id\@c=primary key(id);
quit;
proc sql noprint;
    select count(*) into :mcp_constraints trimmed from dictionary.table_constraints
    where lowcase(constraint_name) in ('c\@id\@a','c\@id\@b','c\@id\@c');
    select count(*) into :mcp_records trimmed from work.\@id\@_records where id=$v and amount=$value;
quit;
%let mcp_observed=&mcp_constraints:&mcp_records;
SAS
});

$family->('negative_lower_bound_temporary_array', $combine, sub {
    my ($shape,$v) = @_;
    my $stride = $shape+1;
    my %slot;
    my @expected;
    for my $seq (0..7) {
        my $subscript=($seq*$stride+$v)%5-2;
        push @expected,join(':',$subscript,$slot{$subscript}//'.');
        $slot{$subscript}=$v+$seq;
    }
    return ('Reuse slots in a temporary array indexed below zero', <<"SAS" . collect('slots',q{cats(subscript,':',prior)},'seq'), join('~',@expected));
data work.\@id\@_slots;
    array cache[-2:2] _temporary_;
    do seq=0 to 7;
        subscript=mod(seq*$stride+$v,5)-2;
        prior=cache[subscript];
        cache[subscript]=$v+seq;
        output;
    end;
run;
SAS
});

$family->('summary_explicit_joint_and_grand_types', "Longitudinal Data and SAS A Programmer's Guide", sub {
    my ($shape,$v) = @_;
    my @shapes=([qw(AX BX AX BY)], [qw(AY AX BX BX)], [qw(AY AY BY BY)], [qw(AX AY BX BY)]);
    my (%sums,@input);
    my $grand=0;
    for my $i (0..3) {
        my ($dept,$band)=split //,$shapes[$shape][$i];
        my $value=$v+$i;
        $sums{"$dept:$band"}+=$value;
        $grand+=$value;
        push @input,"dept='$dept'; band='$band'; amount=$value";
    }
    my @expected=("0:::$grand",map {"3:$_:$sums{$_}"} sort keys %sums);
    return ('Retain only the grand total and two-way class cells with TYPES', table('data','length dept band $1;',@input) . <<'SAS' . collect('summary',q{cats(_type_,':',dept,':',band,':',total)},'_type_,dept,band'), join('~',@expected));
proc summary data=work.@id@_data;
    class dept band;
    types () dept*band;
    var amount;
    output out=work.@id@_summary sum=total;
run;
SAS
});

$family->('report_across_column_arithmetic', 'SAS Guide to Report Writing Examples, Second Edition', sub {
    my ($shape,$v) = @_;
    my @patterns=([qw(AX AY BY)], [qw(AX BX BY)], [qw(AY BX BY)], [qw(AX AY BX BY)]);
    my (%sums,@input);
    for my $i (0..$#{$patterns[$shape]}) {
        my ($dept,$bucket)=split //,$patterns[$shape][$i];
        my $value=$v+$i;
        $sums{"$dept$bucket"}+=$value;
        push @input,"dept='$dept'; bucket='$bucket'; qty=$value";
    }
    my @expected=map { my $x=$sums{"${_}X"}//0; my $y=$sums{"${_}Y"}//0; join(':',$_,$x,$y,$x-$y) } qw(A B);
    return ('Use ACROSS cell sums in a computed report column', table('input','length dept bucket $1;',@input) . <<'SAS' . collect('report',q{cats(dept,':',coalesce(_c2_,0),':',coalesce(_c3_,0),':',balance)},'dept'), join('~',@expected));
proc report data=work.@id@_input nowd out=work.@id@_report;
    columns dept bucket,qty balance;
    define dept / group;
    define bucket / across order=internal;
    define qty / analysis sum;
    define balance / computed;
    compute balance;
        balance=coalesce(_c2_,0)-coalesce(_c3_,0);
    endcomp;
run;
SAS
});

$family->('multilabel_format_amount_totals', $power_format, sub {
    my ($shape,$v) = @_;
    my @codes=([qw(A B C)], [qw(A A B C)], [qw(A B B C)], [qw(A B C C)]);
    my (%sums,@input);
    for my $i (0..$#{$codes[$shape]}) {
        my $code=$codes[$shape][$i];
        my $amount=$v+$i;
        $sums{'All'}+=$amount;
        $sums{$code eq 'C' ? 'Single' : 'Pair'}+=$amount;
        push @input,"group_code='$code'; amount=$amount";
    }
    return ('Sum values in overlapping multilabel groups', table('input','length group_code $1;',@input) . <<'SAS' . collect('summary',q{cats(group_code,':',total)},'group_code'), join('~',map {"$_:$sums{$_}"} sort keys %sums));
proc format;
    value $f@id@x (multilabel) 'A','B','C'='All' 'A','B'='Pair' 'C'='Single';
run;
proc summary data=work.@id@_input nway;
    class group_code / mlf;
    format group_code $f@id@x.;
    var amount;
    output out=work.@id@_summary sum=total;
run;
SAS
});

$family->('append_force_preserves_base_metadata', 'Applied Statistics and the SAS Programming Language, Fourth Edition', sub {
    my ($shape,$v) = @_;
    my @labels=('wide-label',"p$v",'tag with spare text','another tag');
    my $label=$labels[$shape];
    my $needed=substr($label,0,4);
    $needed =~ s/ +\z//;
    my $quoted=lit($label);
    my $expected="1:B$v~2:$needed|4:0";
    return ('Retain the base descriptor when appending wider records', <<"SAS", $expected);
data work.\@id\@_base;
    length label \$4;
    row_id=1; label='B$v';
run;
data work.\@id\@_incoming;
    length label \$24;
    row_id=2; label=$quoted; auxiliary=1;
run;
proc append base=work.\@id\@_base data=work.\@id\@_incoming force nowarn; run;
proc sql noprint;
    select cats(row_id,':',label) into :mcp_rows separated by '~' from work.\@id\@_base order by row_id;
    select length into :mcp_width trimmed from dictionary.columns
        where libname='WORK' and memname=upcase('\@id\@_base') and upcase(name)='LABEL';
    select count(*) into :mcp_aux trimmed from dictionary.columns
        where libname='WORK' and memname=upcase('\@id\@_base') and upcase(name)='AUXILIARY';
quit;
%let mcp_observed=&mcp_rows|&mcp_width:&mcp_aux;
SAS
});

$family->('paired_independent_point_access', $combine, sub {
    my ($shape,$v) = @_;
    my @pairs=([[1,3],[2,1],[1,2]], [[3,1],[1,2],[2,3]], [[2,2],[2,3],[1,1]], [[3,3],[1,3],[3,1]]);
    my @left=($v,$v+1,$v+2);
    my @right=(2*$v,3*$v,4*$v);
    my @program=map {"left_id=$_->[0]; right_id=$_->[1]; ordinal+1; link \@id\@_read; output;"} @{$pairs[$shape]};
    my @expected=map {join(':',$left[$_->[0]-1],$right[$_->[1]-1])} @{$pairs[$shape]};
    my $source=table('left','',map {"left_val=$_"} @left) . table('right','',map {"right_val=$_"} @right);
    my $selection=join "\n",@program;
    return ('Read repeated and crossed observation pairs with two POINT cursors', $source . <<"SAS" . collect('joined',q{cats(left_val,':',right_val)},'ordinal'), join('~',@expected));
data work.\@id\@_joined;
    $selection
    stop;
    \@id\@_read:
    set work.\@id\@_left point=left_id;
    set work.\@id\@_right point=right_id;
    return;
run;
SAS
});

$family->('queued_call_execute_programs', "Carpenter's Complete Guide to the SAS Macro Language, Second Edition", sub {
    my ($shape,$v) = @_;
    my @rows=([$v+2,$v+1],[$v+1,$v+3],[$v,$v+$shape+4]);
    my @expected=map {join(':',@$_)} reverse @rows;
    my $source=table('requests','',map {"id=$_->[0]; value=$_->[1]"} @rows);
    return ('Queue SAS DATA steps whose results are read after dispatch', $source . <<'SAS' . collect('queued',q{cats(id,':',value)},'id'), join('~',@expected));
data _null_;
    set work.@id@_requests;
    call execute(cats('data work.@id@_job',id,'; id=',id,'; value=',value,'; run;'));
run;
data work.@id@_queued;
    set work.@id@_job:;
run;
SAS
});

$family->('sort_compound_ordered_duplicate_partition', 'SAS Programming Tips A Guide to Efficient SAS Processing', sub {
    my ($shape,$v) = @_;
    my @patterns=([qw(A1 A2 A1 B1)], [qw(B2 B2 A2 B1)], [qw(A2 A1 A1 B2)], [qw(B1 A2 B1 A2)]);
    my (%seen,@rows,@input);
    for my $i (0..3) {
        my ($g,$b)=split //,$patterns[$shape][$i];
        my $seq=10*$v+$i;
        my $key="$g$b";
        push @rows,[$g,$b,$seq,$seen{$key}++ ? 'D' : 'K'];
        push @input,"dept='$g'; bucket=$b; seq=$seq";
    }
    my @expected=map {join(':',@$_)} sort { $a->[2]<=>$b->[2] } @rows;
    return ('Distinguish kept and discarded observations by the full BY key', table('input','length dept $1;',@input) . <<'SAS' . collect('partition',q{cats(dept,':',bucket,':',seq,':',destination)},'seq'), join('~',@expected));
proc sort data=work.@id@_input out=work.@id@_kept dupout=work.@id@_dups nodupkey equals;
    by dept descending bucket;
run;
data work.@id@_partition;
    set work.@id@_kept(in=keep_row) work.@id@_dups;
    if keep_row then destination='K'; else destination='D';
run;
SAS
});

$family->('picture_signed_percent_with_multiplier', $power_format, sub {
    my ($shape,$v) = @_;
    my @scaled=($v*125, -$v*125, $v*50+8, -$v*50-6);
    my $n=$scaled[$shape];
    my $value=$n/1000;
    my $expected=($n<0 ? '-' : '') . sprintf('%.1f%%',abs($n)/10);
    return ('Apply a signed percentage PICTURE with an explicit multiplier', <<"SAS" . assigned("put($value,p\@id\@x.)"), $expected);
proc format;
    picture p\@id\@x (round)
       low-<0='009.9%' (prefix='-' mult=1000)
       0-high='009.9%' (mult=1000);
run;
SAS
});

$family->('univariate_compare_two_percentile_definitions', 'Multiple Comparisons and Multiple Tests Using SAS', sub {
    my ($shape,$v) = @_;
    my @sets=([$v,$v+2,$v+6,$v+10], [$v,$v+1,$v+5,$v+7], [-$v-6,-$v-2,$v,$v+4], [$v,$v,$v+2,$v+8]);
    my @x=@{$sets[$shape]};
    my $expected=join(':',$x[0],$x[1],($x[0]+$x[1])/2,($x[1]+$x[2])/2);
    return ('Compare two percentile conventions at exact empirical boundaries', table('input','',map {"x=$_"} reverse @x) . <<'SAS' . collect('paired',q{cats(p25,':',p50,':',q25,':',q50)},'p25'), $expected);
proc univariate data=work.@id@_input noprint pctldef=1;
    var x;
    output out=work.@id@_first pctlpts=25 50 pctlpre=p;
run;
proc univariate data=work.@id@_input noprint pctldef=5;
    var x;
    output out=work.@id@_fifth pctlpts=25 50 pctlpre=q;
run;
data work.@id@_paired;
    merge work.@id@_first work.@id@_fifth;
run;
SAS
});

$family->('weighted_two_predictor_no_intercept', $statistics, sub {
    my ($shape,$v) = @_;
    my @design=([1,0],[0,1],[1,1],[2,1],[-1,2],[1,-1]);
    my ($xx,$xz,$zz,$xy,$zy)=(0,0,0,0,0);
    my @input;
    for my $i (0..$#design) {
        my ($x,$z)=@{$design[$i]};
        my $w=1+($i+$shape)%3;
        my $y=$v*$x + (2-$shape)*$z + $i%3 - 1;
        $xx+=$w*$x*$x; $xz+=$w*$x*$z; $zz+=$w*$z*$z;
        $xy+=$w*$x*$y; $zy+=$w*$z*$y;
        push @input,"x=$x; z=$z; y=$y; copies=$w";
    }
    my $det=$xx*$zz-$xz*$xz;
    my ($bx,$bz)=(($zz*$xy-$xz*$zy)/$det,($xx*$zy-$xz*$xy)/$det);
    return ('Estimate weighted slopes jointly through the origin', table('input','',@input) . <<'SAS' . check_rows('estimate',"not missing(x) and not missing(z) and abs(x-($bx))<1e-8 and abs(z-($bz))<1e-8"), '1:1');
proc reg data=work.@id@_input outest=work.@id@_estimate noprint;
    freq copies;
    model y=x z / noint;
run;
quit;
SAS
});

$family->('glm_unequal_group_contrast', 'Univariate and Multivariate General Linear Models Theory and Applications Using SAS Software', sub {
    my ($shape,$v) = @_;
    my @offsets=([0,1,3],[0,1,2,4],[0,2,5,6,8]);
    my @bases=($v,$v+2,$v+4+$shape);
    my (@input,@means);
    my ($sse,$n)=(0,0);
    for my $g (0..2) {
        my @responses=map {$bases[$g]+$_} @{$offsets[$g]};
        my $mean=sum(@responses)/@responses;
        push @means,$mean;
        $sse+=sum(map {($_-$mean)**2} @responses);
        $n+=@responses;
        push @input,map {"arm=".($g+1)."; response=$_"} @responses;
    }
    my $contrast_ss=($means[2]-$means[0])**2/(1/@{$offsets[0]}+1/@{$offsets[2]});
    my $f=$contrast_ss/($sse/($n-3));
    return ('Compute the F statistic for a contrast with unequal group sizes', table('input','',@input) . <<'SAS' . check_rows('contrast',"DF=1 and not missing(FValue) and abs(FValue-($f))<1e-7"), '1:1');
ods output Contrasts=work.@id@_contrast;
proc glm data=work.@id@_input;
    class arm;
    model response=arm;
    contrast 'Last minus first' arm -1 0 1;
run;
quit;
ods output close;
SAS
});

$family->('frequency_logistic_prediction', 'Logistic Regression Using SAS Theory and Application', sub {
    my ($shape,$v) = @_;
    my ($a,$b,$c,$d)=($v+3,$shape+4,$v+$shape+6,$v+2);
    my ($p0,$p1)=($a/($a+$b),$c/($c+$d));
    my @input=("arm=0; response=1; w=$a", "arm=0; response=0; w=$b", "arm=1; response=1; w=$c", "arm=1; response=0; w=$d");
    return ('Fit a binary logistic model to aggregated frequencies', table('input','',@input) . <<'SAS' . check_rows('prediction',"not missing(prob) and ((arm=0 and abs(prob-($p0))<1e-6) or (arm=1 and abs(prob-($p1))<1e-6))"), '4:4');
proc logistic data=work.@id@_input noprint;
    freq w;
    model response(event='1')=arm / gconv=1e-12;
    output out=work.@id@_prediction p=prob;
run;
SAS
});

$family->('paired_ttest_shifted_null', 'Applied Statistics and the SAS Programming Language, Fourth Edition', sub {
    my ($shape,$v) = @_;
    my @difference=map {$v+$_} (0,1,3,4,7+$shape);
    my $n=@difference;
    my $null=0.5+$shape/2;
    my $mean=sum(@difference)/$n;
    my $sd=sqrt(sum(map {($_-$mean)**2} @difference)/($n-1));
    my $t=($mean-$null)*sqrt($n)/$sd;
    my @input=map {"before=".(20+$_+$difference[$_])."; after=".(20+$_)} 0..$#difference;
    return ('Compare a paired t statistic to a nonzero null', table('input','',@input) . <<"SAS" . check_rows('test',"DF=".($n-1)." and not missing(tValue) and abs(tValue-($t))<1e-8"), '1:1');
ods output TTests=work.\@id\@_test;
proc ttest data=work.\@id\@_input h0=$null;
    paired before*after;
run;
ods output close;
SAS
});

$family->('wilcoxon_scores_with_midrank_ties', 'Categorical Data Analysis Using the SAS System', sub {
    my ($shape,$v) = @_;
    my @shape=([1,2,5,2,3,4], [1,1,4,2,4,5], [2,4,5,1,2,5], [1,3,3,2,3,6]);
    my @values=map {$v+$_} @{$shape[$shape]};
    my (@input,%ranks);
    for my $i (0..$#values) {
        my $group=$i<3 ? 'A' : 'B';
        my $value=$values[$i];
        my $lower=grep {$_<$value} @values;
        my $equal=grep {$_==$value} @values;
        $ranks{$group}+=$lower+($equal+1)/2;
        push @input,"arm='$group'; response=$value";
    }
    return ('Compare Wilcoxon midrank sums with ties across groups', table('input','length arm $1;',@input) . <<'SAS' . collect('scores',q{cats(Class,':',SumOfScores)},'Class'), join('~',map {"$_:$ranks{$_}"} qw(A B)));
ods output WilcoxonScores=work.@id@_scores;
proc npar1way data=work.@id@_input wilcoxon;
    class arm;
    var response;
run;
ods output close;
SAS
});

$family->('stratified_survival_with_tied_censors', 'Survival Analysis Using SAS A Practical Guide', sub {
    my ($shape,$v) = @_;
    my @arms=([[1,1],[2,0],[2,1],[4+$shape,1]], [[1,0],[2,1],[3,1],[3,0],[5+$shape,1]]);
    my (@input,@expected);
    for my $i (0..1) {
        my %deaths;
        my $group=$i+1;
        for my $record (@{$arms[$i]}) {
            my ($time,$event)=@$record;
            push @input,"arm=$group; elapsed=".($time+$v)."; event=$event";
            ++$deaths{$time} if $event;
        }
        my $s=1;
        for my $time (sort {$a<=>$b} keys %deaths) {
            my $risk=grep {$_->[0]>=$time} @{$arms[$i]};
            $s*=1-$deaths{$time}/$risk;
            push @expected,"arm=$group; elapsed=".($time+$v)."; expected=$s";
        }
    }
    my $n=@expected;
    my $setup=table('input','',@input).table('oracle','',@expected);
    return ('Track two Kaplan-Meier risk sets with censored and failed ties', $setup . <<'SAS' . check_rows('compared','not missing(observed) and abs(observed-expected)<1e-9'), "$n:$n");
proc lifetest data=work.@id@_input outsurv=work.@id@_survival noprint;
    time elapsed*event(0);
    strata arm;
run;
proc sql;
    create table work.@id@_compared as
    select a.arm,a.elapsed,a.expected,min(b.survival) as observed
    from work.@id@_oracle as a left join work.@id@_survival as b
      on a.arm=b.arm and a.elapsed=b.elapsed
    group by a.arm,a.elapsed,a.expected;
quit;
SAS
});

$family->('mixed_group_specific_residual_variance', 'SAS System for Mixed Models', sub {
    my ($shape,$v) = @_;
    my (@input,@variance);
    for my $g (1,2) {
        my $scale=$g+$shape;
        my @y=map {$v*$g+$scale*$_} (1,2,3,4,5);
        my $mean=sum(@y)/@y;
        push @variance,sum(map {($_-$mean)**2} @y)/@y;
        push @input,map {"arm=$g; y=$_"} @y;
    }
    my ($smaller,$larger)=@variance;
    return ('Fit separate maximum-likelihood residual variances by group', table('input','',@input) . <<"SAS", '2:1');
ods output CovParms=work.\@id\@_covariance;
proc mixed data=work.\@id\@_input method=ml;
    class arm;
    model y=arm / noint;
    repeated / type=vc group=arm;
run;
ods output close;
proc sql noprint;
    select cats(count(*),':',case when abs(min(Estimate)-$smaller)<1e-4 and abs(max(Estimate)-$larger)<1e-4 then 1 else 0 end)
    into :mcp_observed trimmed from work.\@id\@_covariance;
quit;
SAS
});

$family->('formatted_order_cumulative_frequency', 'Visualizing Categorical Data', sub {
    my ($shape,$v) = @_;
    my @counts=($v+1,$shape+2,$v+3);
    my $n=@counts;
    my @expected=("1:$counts[0]:".($counts[0]+$counts[1]+$counts[2]),
        "2:$counts[1]:$counts[1]", "3:$counts[2]:".($counts[1]+$counts[2]));
    my @input=map {"code=".($_+1)."; weight=$counts[$_]"} reverse 0..$n-1;
    return ('Accumulate weighted counts in formatted rather than raw numeric order', table('input','',@input) . <<'SAS' . collect('freq',q{cats(code,':',count,':',cum_freq)},'code'), join('~',@expected));
proc format;
    value f@id@x 1='Z' 2='A' 3='M';
run;
proc freq data=work.@id@_input order=formatted noprint;
    weight weight;
    tables code / out=work.@id@_freq outcum;
    format code f@id@x.;
run;
SAS
});

$family->('compare_chained_update_missing_modes', $combine, sub {
    my ($shape,$v) = @_;
    my $original=$v+$shape;
    my $second=$v+4+$shape;
    my @normal=("1:$original:".($v+8), "2:$second:".($v+9));
    my @overwrite=("1:.:".($v+8), "2:$second:.");
    if ($shape % 2) {
        $normal[0]="1:".($v+5).":".($v+8);
        $overwrite[0]=$normal[0];
    }
    my $interim=$shape%2 ? $v+5 : '.';
    my $input=table('master','',"id=1; x=$original; y=".($v+1), "id=2; x=".($v+2)."; y=".($v+9)) .
        table('transactions','',"id=1; x=.; y=".($v+6),"id=1; x=$interim; y=".($v+8),"id=2; x=$second; y=.");
    my $expected=join('~',(map {"A:$_"} @normal),(map {"B:$_"} @overwrite));
    return ('Apply two transactions to one key under both missing-value update modes', $input . <<'SAS' . collect('both',q{cats(mode,':',id,':',x,':',y)},'mode,id'), $expected);
data work.@id@_normal;
    update work.@id@_master work.@id@_transactions;
    by id;
run;
data work.@id@_overwrite;
    update work.@id@_master work.@id@_transactions updatemode=nomissingcheck;
    by id;
run;
data work.@id@_both;
    set work.@id@_normal(in=normal) work.@id@_overwrite;
    if normal then mode='A'; else mode='B';
run;
SAS
});

$family->('exchange_dataset_names_and_descriptors', $tips, sub {
    my ($shape,$v) = @_;
    my ($l,$r)=($v+$shape,2*$v+$shape+1);
    my $setup=table('left','label payload="Left";',"payload=$l") . table('right','label payload="Right";',"payload=$r");
    return ('Keep labels attached to data when exchanging member names', $setup . <<'SAS' . collect('members',q{cats(member,':',payload,':',varlabel)},'member'), "L:$r:Right~R:$l:Left");
proc datasets lib=work nolist;
    exchange @id@_left=@id@_right;
quit;
data work.@id@_l;
    set work.@id@_left;
    member='L'; varlabel=vlabel(payload);
run;
data work.@id@_r;
    set work.@id@_right;
    member='R'; varlabel=vlabel(payload);
run;
data work.@id@_members;
    set work.@id@_l work.@id@_r;
run;
SAS
});

$family->('format_search_order_and_fallback', 'Applied Statistics and the SAS Programming Language, Fourth Edition', sub {
    my ($shape,$v) = @_;
    my ($catalogs,$expected)=$shape%2
        ? ('work.@id@_fb work.@id@_fa', "B$v|Only".($v+$shape))
        : ('work.@id@_fa work.@id@_fb', "A$v|Only".($v+$shape));
    my $other=$v+$shape;
    return ('Select a same-named format by FMTSEARCH and fall back for another name', <<"SAS", $expected);
proc format library=work.\@id\@_fa;
    value f\@id\@x 1='A$v';
run;
proc format library=work.\@id\@_fb;
    value f\@id\@x 1='B$v';
    value g\@id\@x 1='Only$other';
run;
options fmtsearch=($catalogs);
data _null_;
    call symputx('mcp_observed',catx('|',put(1,f\@id\@x.),put(1,g\@id\@x.)),'G');
run;
options fmtsearch=(work library);
SAS
});

$family->('call_scan_quoted_token_offsets', $functions, sub {
    my ($shape,$v) = @_;
    my @raw=("r$v",qq{"inner|$v"},"end$v");
    my @requests=(1,2,-1,4);
    my $request=$requests[$shape];
    my $index=$request<0 ? @raw+$request : $request-1;
    my ($pos,$len,$text)=(0,0,'<none>');
    if ($index>=0 && $index<@raw) {
        $pos=1;
        $pos+=length($raw[$_])+1 for 0..$index-1;
        $text=$raw[$index];
        $len=length $text;
    }
    my $sas=lit(join('|',@raw));
    return ('Recover byte offsets and lengths around a quoted delimiter', <<"SAS", "$pos:$len:$text");
data _null_;
    length token \$40;
    source=$sas;
    call scan(source,$request,offset,width,'|','q');
    if offset>0 then token=substr(source,offset,width);
    else token='<none>';
    call symputx('mcp_observed',cats(offset,':',width,':',token),'G');
run;
SAS
});

$family->('sql_having_distinct_selected_values', $sql_book, sub {
    my ($shape,$v) = @_;
    my @groups=([qw(a a b c)], [qw(a b b a)], [qw(c d d e)]);
    my (@input,@expected);
    my $threshold=2+$shape%2;
    for my $j (0..2) {
        my $g=$v+$j;
        my (%kept,$passes);
        $passes=0;
        for my $i (0..3) {
            my $name=$groups[$j][$i];
            my $flag=($shape+$i+$j)%4>=$j ? 1 : 0;
            if ($flag) { ++$passes; $kept{$name}=1; }
            push @input,"grp=$g; category='$name'; flag=$flag";
        }
        push @expected,join(':',$g,$passes,scalar keys %kept) if $passes >= $threshold && keys %kept>=2;
    }
    return ('Filter grouped counts using CALCULATED aliases and conditional DISTINCT', table('input','length category $1;',@input) . <<"SAS" . collect('summary',q{cats(grp,':',passes,':',categories)},'grp'), join('~',@expected));
proc sql;
    create table work.\@id\@_summary as
    select grp, sum(flag) as passes,
        count(distinct case when flag=1 then category else ' ' end) as categories
    from work.\@id\@_input
    group by grp
    having calculated passes >= $threshold and calculated categories >= 2;
quit;
SAS
});

die 'Expected 500 original online sample-inspired programs' unless @$cases==500;
return $cases;
