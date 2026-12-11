use strict;
use warnings;
use File::Basename qw(dirname);
use lib dirname(__FILE__);
use List::Util qw(sum);
use SAS_Sample_Cases qw(sample_catalog lit table collect assigned);

my ($cases, $family) = sample_catalog(2101);
my $external = 'Reading External Data Files Using SAS Examples Handbook';
my $functions = 'SAS Functions by Example';
my $combine = 'Combining and Modifying SAS Data Sets Examples, Version 6, First Edition';
my $base = 'Step-by-Step Programming with Base SAS Software';
my $tips = 'In the Know...SAS Tips and Techniques From Around the Globe, Second Edition';
my $formats = 'The Power of PROC FORMAT';
my $macro = "Carpenter's Complete Guide to the SAS Macro Language, Second Edition";
my $sql = "SAS SQL Procedure User's Guide, Version 8";
my $statistics = 'Applied Statistics and the SAS Programming Language, Fourth Edition';
my $clinical = 'Analysis of Clinical Trials Using SAS A Practical Guide';

$family->('filevar_switch_with_independent_end_markers', $external, sub {
    my ($shape, $v) = @_;
    my ($first, $second) = ($shape+1, 5-$shape);
    my $expected = join '~', (map { "1:".($v+$_) } 1..$first),
        (map { "2:".(10*$v+$_) } 1..$second);
    return ('Read every record from two FILEVAR members of unequal size',
        <<"SAS" . collect('readback', q{cats(member,':',value)}, 'member,value'), $expected);
data _null_;
    length location \$1024;
    do member=1 to 2;
        location=cats(pathname('WORK'),'/\@id\@_',member,'.txt');
        file scratch filevar=location;
        if member=1 then do row=1 to $first;
            value=$v+row;
            put value;
        end;
        else do row=1 to $second;
            value=10*$v+row;
            put value;
        end;
    end;
run;
data work.\@id\@_readback;
    length location \$1024;
    do member=1 to 2;
        location=cats(pathname('WORK'),'/\@id\@_',member,'.txt');
        infile scratch filevar=location end=last_record;
        do until(last_record);
            input value;
            output;
        end;
    end;
    stop;
run;
SAS
});

$family->('varying_informat_adjacent_numeric_column', $external, sub {
    my ($shape, $v) = @_;
    my $width = $shape+1;
    my $word = substr('ALPHA',0,$width);
    my $code = 20+3*$v+$shape;
    my $record = sprintf '%d%s%02d',$width,$word,$code;
    return ('Read a runtime-width field followed immediately by a numeric field',
        <<"SAS" . collect('raw',q{cats(lengthn(word),':',word,':',code)},'code'), "$width:$word:$code");
data work.\@id\@_raw;
    input width 1. word \$varying12. width code 2.;
    datalines4;
$record
;;;;
run;
SAS
});

$family->('inputn_selects_date_informat_at_runtime', $functions, sub {
    my ($shape, $v) = @_;
    my ($month, $day, $year) = (2+$v, 10+$shape, 2020+$v);
    my @key = qw(date9. yymmdd8. mmddyy10. ddmmyy10.);
    my @inputs = (
        sprintf('%02d%s%04d', $day, (qw(JAN FEB MAR APR MAY JUN JUL AUG SEP OCT NOV DEC))[$month-1], $year),
        sprintf('%04d%02d%02d', $year,$month,$day),
        sprintf('%02d/%02d/%04d', $month,$day,$year),
        sprintf('%02d/%02d/%04d', $day,$month,$year),
    );
    my $expected = sprintf '%04d%02d%02d',$year,$month,$day;
    return ('Select an informat at execution for four syntactically different dates',
        assigned('put(inputn('.lit($inputs[$shape]).','.lit($key[$shape]).'),yymmddn8.)'), $expected);
});

$family->('call_prxchange_replacement_limit_and_captures', $functions, sub {
    my ($shape, $v) = @_;
    my $limit = (1,2,3,-1)[$shape];
    my $input = "A$v B".($v+1)." C".($v+10)." D".($v+20);
    my @tokens = split / /,$input;
    my @expected = map {
        $limit == -1 || $_ < $limit
            ? substr($tokens[$_],1).substr($tokens[$_],0,1) : $tokens[$_]
    } 0..$#tokens;
    my $setup = table('raw','length text $40;',"text='$input'; limit=$limit");
    return ('Modify a string in place with capture reordering and a replacement limit',
        $setup . <<'SAS', join(' ',@expected));
data _null_;
    set work.@id@_raw;
    expression=prxparse('s/([A-Z])([0-9]+)/$2$1/');
    call prxchange(expression,limit,text);
    call symputx('mcp_observed',text,'G');
run;
SAS
});

$family->('nvalid_v7_and_any_name_rules', 'SAS Macro Programming Made Easy, Second Edition', sub {
    my ($shape, $v) = @_;
    my @names = ("_score$v", $v.'score', "score-$v", ('x'x32).$v);
    my $name = lit($names[$shape]);
    my $expected = ('1:1','0:1','0:1','0:0')[$shape];
    return ('Validate the same proposed variable name under V7 and ANY rules',
        assigned("cats(nvalid($name,'V7'),':',nvalid($name,'ANY'))"), $expected);
});

$family->('shifted_self_merge_dataset_lead', $combine, sub {
    my ($shape, $v) = @_;
    my @values = map { $v + $_*($shape+2) } 0..$shape+2;
    my @rows = map { "amount=$_" } @values;
    my $expected = join '~', map { "$values[$_]:".($values[$_+1] // '.') } 0..$#values;
    return ('Read the following observation with a shifted self-merge',
        table('input','',@rows) . <<'SAS' . collect('lead',q{cats(amount,':',next_amount)},'seq'), $expected);
data work.@id@_lead;
    merge work.@id@_input work.@id@_input(firstobs=2 keep=amount rename=(amount=next_amount));
    seq=_n_;
run;
SAS
});

$family->('descriptor_range_and_prefix_name_lists', $base, sub {
    my ($shape, $v) = @_;
    my @listed = @{[
        [qw(metric_a padding metric_b)], [qw(metric_a metric_b)], [qw(padding metric_b tail)], [qw(metric_b tail)]
    ]->[$shape]};
    my $keep = ('metric_a--metric_b','metric:','padding--tail','metric_b tail')[$shape];
    my %value = (metric_a=>$v, padding=>2*$v, metric_b=>3*$v, tail=>4*$v);
    my $expected = join '~', map { "$_:$value{$_}" } @listed;
    my $setup = table('columns','retain metric_a padding metric_b tail;',
        join('; ',map { "$_=$value{$_}" } qw(metric_a padding metric_b tail)));
    return ('Check that a KEEP range selects intervening descriptor columns and a prefix list does not',
        $setup . <<"SAS", $expected);
data _null_;
    set work.\@id\@_columns(keep=$keep);
    array selected[*] _numeric_;
    length observed \$180;
    do i=1 to dim(selected);
        observed=catx('~',observed,cats(vname(selected[i]),':',selected[i]));
    end;
    call symputx('mcp_observed',observed,'G');
run;
SAS
});

$family->('catalog_source_member_round_trip', $tips, sub {
    my ($shape, $v) = @_;
    my @texts = ('A & B;', 'note: 1/2', '%name ~ token', '/* text */');
    my $first = lit("$texts[$shape] $v");
    my $second = lit("record ".($v+$shape+1));
    my $expected = "$texts[$shape] $v~record ".($v+$shape+1);
    return ('Round-trip two literal strings via a SAS catalog SOURCE member',
        <<"SAS" . collect('catalog_text','text','seq') . "filename \@id\@ clear;\n", $expected);
filename \@id\@ catalog 'work.\@id\@_catalog.notes.source';
data _null_;
    file \@id\@;
    put $first;
    put $second;
run;
data work.\@id\@_catalog_text;
    infile \@id\@ truncover;
    input text \$char80.;
    seq=_n_;
run;
SAS
});

$family->('macro_qscan_empty_and_masked_tokens', $macro, sub {
    my ($shape, $v) = @_;
    my @tokens = ('', "dose,$v", '%pending', '&unresolved');
    my $pos = $shape+1;
    my $list = join '|', @tokens, "tail$v";
    my $expected = "[$tokens[$shape]]";
    return ('Extract macro tokens containing literal macro triggers, commas, and empty fields', <<"SAS", $expected);
%let mcp_list=%nrstr($list);
%let mcp_observed=[%qscan(%superq(mcp_list),$pos,%str(|),m)];
SAS
});

$family->('picture_format_calendar_directives', $formats, sub {
    my ($shape, $v) = @_;
    my ($year,$month,$day) = (2000+$v, $shape+1, 2*$v-1);
    my $expected = sprintf '%04d-%02d-%02d',$year,$month,$day;
    return ('Render a date through PICTURE calendar directives', <<'SAS' .
proc format;
    picture @id@stamp other='%Y-%0m-%0d' (datatype=date);
run;
SAS
        assigned("put(mdy($month,$day,$year),\@id\@stamp.)"), $expected);
});

$family->('sql_into_retains_value_when_no_rows_match', $sql, sub {
    my ($shape, $v) = @_;
    my $key = $shape+1;
    my $query = $shape % 2 ? $key : 10+$key;
    my $expected = $query == $key ? "$v:1" : "prior$v:0";
    return ('Observe SQL INTO assignment and SQLOBS for empty and singleton results',
        table('input','',"key=$key; n=$v") . <<"SAS", $expected);
%let mcp_capture=prior$v;
proc sql noprint;
    select n into :mcp_capture trimmed from work.\@id\@_input where key=$query;
quit;
%let mcp_observed=&mcp_capture:&sqlobs;
SAS
});

$family->('sql_create_like_empty_format_and_label', $sql, sub {
    my ($shape, $v) = @_;
    my $format = 'z'.($shape+3).'.';
    my $label = "Patient count $v";
    my $setup = table('template',"length region \$8 count 8; format count $format; label count='$label';",
        "region='X'; count=$v");
    return ('Clone an empty SQL table with the numeric width, format, and label intact', $setup . <<'SAS',
proc sql noprint;
    create table work.@id@_copy like work.@id@_template;
    select count(*) into :mcp_copy_count trimmed from work.@id@_copy;
    select cats(type,':',length,':',upcase(format),':',label) into :mcp_copy_meta trimmed
    from dictionary.columns
    where libname='WORK' and memname=upcase('@id@_copy') and upcase(name)='COUNT';
quit;
%let mcp_observed=&mcp_copy_count:&mcp_copy_meta;
SAS
        '0:num:8:'.uc($format).":$label");
});

$family->('univariate_extreme_rows_from_ods', "Cody's Data Cleaning Techniques Using SAS Software", sub {
    my ($shape, $v) = @_;
    my @values = map { 5*$v + $_ } (3,-4,7+$shape,2,-9-$shape,5,6,-2);
    my @ordered = sort { $a <=> $b } @values;
    my @rows = map { "value=$_" } @values;
    my $expected = "$ordered[0]:$ordered[-2]~$ordered[1]:$ordered[-1]";
    return ('Check the two lowest and highest observations captured from ODS',
        table('input','',@rows) . <<'SAS' . collect('extremes',q{cats(low,':',high)},'low'), $expected);
ods output ExtremeObs=work.@id@_extremes;
proc univariate data=work.@id@_input nextrobs=2;
    var value;
run;
ods output close;
SAS
});

$family->('stdize_range_transformation_with_missing_input', 'Statistical Analysis of Medical Data Using SAS', sub {
    my ($shape, $v) = @_;
    my $lower = $v-$shape;
    my $range = 4+4*$shape;
    my @values = ($lower+$range, '.', $lower+($shape+1), $lower, $lower+3*($shape+1));
    my @rows = map { "seq=".($_+1)."; x=$values[$_]" } 0..$#values;
    my $expected = join '~', map { $_ eq '.' ? '.' : int(10000*($_-$lower)/$range+.5) } @values;
    return ('Check range scaling with a missing value and unsorted inputs',
        table('input','',@rows) . <<'SAS' . collect('scales','round(10000*x)','seq'), $expected);
proc stdize data=work.@id@_input out=work.@id@_scales method=range;
    var x;
run;
SAS
});

$family->('compare_absolute_tolerance_sysinfo_bit', "Cody's Data Cleaning Techniques Using SAS Software", sub {
    my ($shape, $v) = @_;
    my $delta = (0.0625,-0.0625,0.1875,-0.1875)[$shape];
    my $shifted = $v+$delta;
    my $expected = abs($delta) > 0.125 ? 4096 : 0;
    my $setup = table('base','',"id=1; value=$v","id=2; value=".($v+7)) .
        table('candidate','',"id=1; value=$shifted","id=2; value=".($v+7));
    return ('Check the PROC COMPARE unequal-value bit on either side of an absolute tolerance',
        $setup . <<'SAS', $expected);
proc compare base=work.@id@_base compare=work.@id@_candidate
    method=absolute criterion=0.125 noprint;
    id id;
run;
%let mcp_observed=%sysfunc(band(&sysinfo,4096));
SAS
});

$family->('datasets_age_rotates_work_members', $base, sub {
    my ($shape, $v) = @_;
    my ($current,$first,$oldest) = ($v, 2*$v+$shape, 40+$v);
    my $setup = table('current','',"value=$current") .
        table('first','',"value=$first") . table('oldest','',"value=$oldest");
    return ('Rotate two retained snapshots and discard the oldest WORK member', $setup . <<'SAS',
proc datasets library=work nolist;
    age @id@_current @id@_first @id@_oldest;
quit;
proc sql noprint;
    select cats(a.value,':',b.value,':',exist('work.@id@_current')) into :mcp_observed trimmed
    from work.@id@_first a, work.@id@_oldest b;
quit;
SAS
        "$current:$first:0");
});

$family->('frequency_chisquare_unequal_prespecified_proportions', $statistics, sub {
    my ($shape, $v) = @_;
    my @weights = ($v+5+$shape, $v+8, $v+16-$shape);
    my @p = (0.20,0.30,0.50);
    my $n = sum(@weights);
    my $chi2 = sum(map { ($weights[$_]-$n*$p[$_])**2/($n*$p[$_]) } 0..$#p);
    my @rows = map { "category=".($_+1)."; weight=$weights[$_]" } 0..$#weights;
    return ('Verify a weighted goodness-of-fit test under unequal expected proportions',
        table('input','',@rows) . <<'SAS' . collect('chisq','round(100000*_pchi_)','_pchi_'), int(100000*$chi2+.5));
proc freq data=work.@id@_input order=internal;
    tables category / testp=(20 30 50);
    weight weight;
    output out=work.@id@_chisq chisq;
run;
SAS
});

$family->('genmod_gamma_log_link_group_means', 'Statistical Analysis of Medical Data Using SAS', sub {
    my ($shape, $v) = @_;
    my ($left,$right) = ($v+5,$v+9+2*$shape);
    my @first = ($left-2,$left-1,$left+1,$left+2);
    my @second = ($right-3,$right-$shape,$right+$shape,$right+3,$right);
    my @rows = ((map { "grp=1; response=$_" } @first),(map { "grp=2; response=$_" } @second));
    my $expected = '1:'.(1000*$left).':'.scalar(@first).'~2:'.(1000*$right).':'.scalar(@second);
    return ('Recover Gamma log-link fitted means for two groups of positive outcomes',
        table('input','',@rows) . <<'SAS', $expected);
proc genmod data=work.@id@_input;
    class grp;
    model response=grp / dist=gamma link=log;
    output out=work.@id@_fitted pred=fitted;
run;
proc sql noprint;
    select cats(grp,':',round(1000*mean(fitted)),':',count(*))
    into :mcp_observed separated by '~'
    from work.@id@_fitted group by grp order by grp;
quit;
SAS
});

$family->('glm_lsmeans_balance_unequal_cell_counts', 'Applied Multivariate Statistics with SAS Software, Second Edition', sub {
    my ($shape, $v) = @_;
    my @rows;
    for my $grp (1..2) {
        for my $block (1..2) {
            my $centre = $v+3*$grp+4*$block;
            my $count = 3+($grp+$block+$shape)%4;
            push @rows, map { "grp=$grp; block=$block; y=".($centre+2*$_-$count-1) } 1..$count;
        }
    }
    my $expected = join '~', map { "$_:".($v+3*$_+6) } 1..2;
    return ('Verify block-adjusted group means from an additive model with unequal cell counts',
        table('input','',@rows) . <<'SAS' . collect('means',q{cats(grp,':',round(lsmean,.001))},'grp'), $expected);
proc glm data=work.@id@_input;
    class grp block;
    model y=grp block;
    lsmeans grp / out=work.@id@_means;
quit;
SAS
});

$family->('expand_trailing_moving_sum_without_interpolation',
    'Forecasting Examples for Business and Economics Using SAS', sub {
    my ($shape, $v) = @_;
    my @values = map { 2*$v+$_**2+$shape*$_ } 1..5+$shape;
    my @rows = map { "day=".($_+($v*10))."; amount=$values[$_]" } 0..$#values;
    my $expected = join '~', map {
        ($_+($v*10)).':'.($values[$_-2]+$values[$_-1]+$values[$_])
    } 2..$#values;
    my $from = $v*10+2;
    return ('Check complete trailing three-period sums on a regularly spaced series',
        table('input','format day date9.;',@rows) . <<"SAS", $expected);
proc expand data=work.\@id\@_input out=work.\@id\@_sums from=day to=day method=none;
    id day;
    convert amount=rolling / transformout=(movsum 3);
run;
proc sql noprint;
    select cats(put(day,best12.),':',rolling) into :mcp_observed separated by '~'
    from work.\@id\@_sums where day >= $from order by day;
quit;
SAS
});

$family->('lifetest_median_with_late_censoring', $clinical, sub {
    my ($shape, $v) = @_;
    my $n = 7+2*$shape;
    my @events = map { $v + 2*$_ } 1..$n;
    my @rows = map { "time=$events[$_]; event=".($_ < $n-2 ? 1 : 0) } 0..$#events;
    my $median = $events[int($n/2)];
    return ('Check the Kaplan-Meier median time when censoring starts after the median event',
        table('followup','',@rows) . <<'SAS', $median);
ods output Quartiles=work.@id@_quartiles;
proc lifetest data=work.@id@_followup;
    time time*event(0);
run;
ods output close;
proc sql noprint;
    select put(estimate,best12.) into :mcp_observed trimmed
    from work.@id@_quartiles where percent=50;
quit;
SAS
});

$family->('regression_internally_studentized_residuals',
    'Regression and ANOVA  An Integrated Approach Using SAS Software', sub {
    my ($shape, $v) = @_;
    my @x = (-3,-1,0,2,4,5);
    my @y = map { $v*$_ + ($shape+1)*$_**2 + ($_==2 ? 5 : 0) } @x;
    my $mean_x = sum(@x)/@x;
    my $mean_y = sum(@y)/@y;
    my $ss_x = sum(map { ($_-$mean_x)**2 } @x);
    my $slope = sum(map { ($x[$_]-$mean_x)*($y[$_]-$mean_y) } 0..$#x)/$ss_x;
    my @residuals = map { $y[$_] - ($mean_y+$slope*($x[$_]-$mean_x)) } 0..$#x;
    my $mse = sum(map { $_**2 } @residuals)/(@x-2);
    my @observed = map { $residuals[$_]/sqrt($mse*(1-1/@x-($x[$_]-$mean_x)**2/$ss_x)) } 0..$#x;
    my $expected = join '~', map { ($_ < 0 ? -1 : 1)*int(10000*abs($_)+.5) } @observed;
    my @rows = map { "x=$x[$_]; y=$y[$_]" } 0..$#x;
    return ('Calculate leverage-adjusted residuals independently of PROC REG',
        table('input','',@rows) . <<'SAS' . collect('student','round(10000*student)','x'), $expected);
proc reg data=work.@id@_input noprint;
    model y=x;
    output out=work.@id@_student student=student;
quit;
SAS
});

$family->('transpose_grouped_two_series_without_id', $clinical, sub {
    my ($shape, $v) = @_;
    my @rows;
    my @expected;
    for my $grp (1..2) {
        my $base = 10*$v+$shape+$grp;
        my ($x1,$x2,$y1,$y2)=($base,$base+1,2*$base,2*$base+2);
        push @rows, "grp=$grp; x=$x1; y=$y1","grp=$grp; x=$x2; y=$y2";
        push @expected, "$grp:x:$x1:$x2", "$grp:y:$y1:$y2";
    }
    return ('Check the source variable name and positional columns for two series within each BY group',
        table('input','',@rows) . <<'SAS' . collect('wide',q{cats(grp,':',series,':',m1,':',m2)},'grp,series'), join('~',@expected));
proc transpose data=work.@id@_input out=work.@id@_wide name=series prefix=m;
    by grp;
    var x y;
run;
SAS
});

$family->('tab_export_import_temporary_fileref',
    'The Little SAS Book A Primer, Third Edition', sub {
    my ($shape, $v) = @_;
    my @names = map { $_.$v } ('dose-A ', 'wave & ', 'turn, ', 'block ~ ');
    my $first = $names[$shape];
    my $other = $names[($shape+1)%@names].'-B';
    my $expected = "1:$first:$v~2:$other:".(-$v);
    my $setup = table('input','length name $20;',
        "id=1; name=".lit($first)."; amount=$v",
        "id=2; name=".lit($other)."; amount=".(-$v));
    return ('Export and import two tab-delimited rows with a temporary fileref',
        $setup . <<'SAS' . collect('imported',q{cats(id,':',name,':',amount)},'id'), $expected);
filename @id@ temp;
proc export data=work.@id@_input outfile=@id@ dbms=tab replace;
run;
proc import datafile=@id@ out=work.@id@_imported dbms=tab replace;
    getnames=yes;
    guessingrows=20;
run;
filename @id@ clear;
SAS
});

$family->('double_dow_loop_group_centering', $combine, sub {
    my ($shape, $v) = @_;
    my (@rows,@expected);
    for my $grp (1..2) {
        my @measurements = map { $grp*$v+$_**2 } 1..$shape+$grp+1;
        my $total = sum(@measurements);
        for my $i (0..$#measurements) {
            my $idx = $i+1;
            push @rows,"grp=$grp; seq=$idx; y=$measurements[$i]";
            push @expected, "$grp:$idx:".(@measurements*$measurements[$i]-$total);
        }
    }
    return ('Compute group statistics on the first pass and center every original row on the second',
        table('input','',@rows) . <<'SAS' . collect('centered',q{cats(grp,':',seq,':',centered)},'grp,seq'), join('~',@expected));
data work.@id@_centered;
    n=0;
    total=0;
    do until(last.grp);
        set work.@id@_input;
        by grp;
        n+1;
        total+y;
    end;
    do until(last.grp);
        set work.@id@_input;
        by grp;
        centered=n*y-total;
        output;
    end;
    keep grp seq centered;
run;
SAS
});

die 'Expected 500 original SAS book-inspired programs' unless @$cases == 500;
return $cases;
