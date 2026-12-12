use strict;
use warnings;
use File::Basename qw(dirname);
use lib dirname(__FILE__);
use List::Util qw(sum);
use SAS_Sample_Cases qw(sample_catalog lit table collect assigned);

my ($cases, $family) = sample_catalog(3101);
my $external = 'Reading External Data Files Using SAS Examples Handbook';
my $base = 'Step-by-Step Programming with Base SAS Software';
my $combine = 'Combining and Modifying SAS Data Sets Examples, Version 6, First Edition';
my $tips = 'In the Know...SAS Tips and Techniques From Around the Globe, Second Edition';
my $clean = "Cody's Data Cleaning Techniques Using SAS Software";
my $formats = 'The Power of PROC FORMAT';
my $sql = 'PROC SQL Beyond the Basics Using SAS';
my $clinical_stats = 'Common Statistical Methods for Clinical Research with SAS Examples, Second Edition';
my $handbook = 'A Handbook of Statistical Analyses Using SAS, Second Edition';

$family->('padded_short_records_preserve_fixed_character_positions', $clean, sub {
    my ($shape,$v) = @_;
    my $fragment = substr('SEED',0,1+$shape);
    my $first = sprintf '%02d%s',$v,$fragment;
    my $second = sprintf '%02d%s%04d',20+$v,'PROBE ',100+$v;
    my $expected = join '~',
        "$v:".uc(unpack('H*',sprintf('%-6s',$fragment))).':0',
        (20+$v).':'.uc(unpack('H*','PROBE ')).':4';
    return ('Pad short records and preserve exact bytes in the fixed-width field',
        <<"SAS" . collect('raw',q{cats(id,':',put(word,$hex12.),':',lengthn(tail))},'id'), $expected);
filename \@id\@ temp;
data _null_;
    file \@id\@;
    put '$first';
    put '$second';
run;
data work.\@id\@_raw;
    infile \@id\@ pad lrecl=12;
    input \@1 id 2. \@3 word \$char6. \@9 tail \$char4.;
run;
filename \@id\@ clear;
SAS
});

$family->('recfm_n_binary_bytes_round_trip', $external, sub {
    my ($shape,$v) = @_;
    my @middle = ([0,10], [13,10,0], [9,32,1,13], [0,0,127,31,10]);
    my @bytes = ($v,@{$middle[$shape]},65+$v);
    my $width = @bytes;
    my $hex = uc unpack('H*',pack('C*',@bytes));
    my $hex_width = 2*$width;
    return ('Read and write exact binary bytes through a temporary RECFM=N fileref', <<"SAS", $hex);
filename \@id\@ temp;
data _null_;
    file \@id\@ recfm=n;
    put '${hex}'x;
run;
data _null_;
    infile \@id\@ recfm=n;
    input raw \$char$width.;
    call symputx('mcp_observed',put(raw,\$hex$hex_width.),'G');
    stop;
run;
filename \@id\@ clear;
SAS
});

$family->('file_dsd_round_trip_quoted_and_missing_fields', $tips, sub {
    my ($shape,$v) = @_;
    my @tokens = ('turn|left','two "quotes"','word with spaces',"sample's label");
    my $token = $tokens[$shape].$v;
    my $second = $v+$shape+10;
    my $expected = "1:$token:.~2:plain:$second";
    my $setup = table('source','length name $30;',
        "id=1; name=".lit($token)."; amount=.",
        "id=2; name='plain'; amount=$second");
    return ('Round-trip delimiters, embedded quotes, apostrophes, and missing numeric values',
        $setup . <<'SAS' . collect('read',q{cats(id,':',name,':',amount)},'id'), $expected);
filename @id@ temp;
data _null_;
    set work.@id@_source;
    file @id@ dsd dlm='|';
    put id name amount;
run;
data work.@id@_read;
    infile @id@ dsd dlm='|' truncover;
    length name $30;
    input id name :$30. amount;
run;
filename @id@ clear;
SAS
});

$family->('sort_descriptor_positions_and_physical_sequence', $base, sub {
    my ($shape,$v) = @_;
    my @rows = ("grp=$v; rank=3", "grp=".($v+1)."; rank=".($shape+2),
        "grp=$v; rank=2", "grp=".($v+1)."; rank=1");
    my $sorted = ($v+1).":1~".($v+1).':'.($shape+2)."~$v:2~$v:3";
    return ('Verify the sort-key positions and physical row order after a descending sort',
        table('input','',@rows) . <<'SAS', "grp:1~rank:2/$sorted");
proc sort data=work.@id@_input out=work.@id@_sorted;
    by descending grp rank;
run;
proc contents data=work.@id@_sorted out=work.@id@_metadata noprint;
run;
data work.@id@_physical;
    set work.@id@_sorted;
    seq=_n_;
run;
proc sql noprint;
    select cats(lowcase(name),':',abs(sortedby)) into :mcp_keys separated by '~'
        from work.@id@_metadata where sortedby ne 0 order by abs(sortedby);
    select cats(grp,':',rank) into :mcp_rows separated by '~'
        from work.@id@_physical order by seq;
quit;
%let mcp_observed=&mcp_keys/&mcp_rows;
SAS
});

$family->('match_merge_retains_input_flags_through_by_group', $combine, sub {
    my ($shape,$v) = @_;
    my $second = $v+10+$shape;
    my $common = 30+$shape;
    my $setup = table('left','',"key=1; seq=1; amount=$v",
        "key=1; seq=2; amount=$second","key=2; seq=1; amount=11","key=4; seq=1; amount=13")
        . table('right','',"key=1; weight=$common","key=3; weight=70","key=4; weight=90");
    my $expected = "1:11:$v:$common~1:11:$second:$common~2:10:11:.~3:01:.:70~4:11:13:90";
    return ('Track BY-group provenance across one-to-many and unmatched merge rows',
        $setup . <<'SAS' . collect('merged',q{cats(key,':',leftflag,rightflag,':',amount,':',weight)},'key,seq'), $expected);
data work.@id@_merged;
    merge work.@id@_left(in=left) work.@id@_right(in=right);
    by key;
    leftflag=left;
    rightflag=right;
run;
SAS
});

$family->('modify_point_replaces_nonconsecutive_observations', $combine, sub {
    my ($shape,$v) = @_;
    my @original = map { $v+10*$_ } 1..5;
    my @positions = (5,1+$shape,5);
    my @change;
    my @expected = @original;
    for my $i (0..$#positions) {
        my $value = 100+4*$v+$i;
        push @change, "position=$positions[$i]; replacement=$value";
        $expected[$positions[$i]-1]=$value;
    }
    my $setup = table('source','',map { "id=".($_+1)."; amount=$original[$_]" } 0..$#original)
        . table('updates','',@change);
    return ('Replace observations at out-of-order positions and replace the same position twice',
        $setup . <<'SAS' . collect('source',q{cats(id,':',amount)},'id'),
data work.@id@_source;
    set work.@id@_updates;
    modify work.@id@_source point=position;
    amount=replacement;
    replace;
run;
SAS
        join('~',map { ($_+1).":$expected[$_]" } 0..$#expected));
});

$family->('copy_selected_work_member_retains_index_and_label',
    'SAS Programming in the Pharmaceutical Industry', sub {
    my ($shape,$v) = @_;
    my $count = 2+$shape;
    my $label = "Copy fixture $v";
    my @rows = map { "key=$_; value=".($v+$_) } 1..$count;
    my $setup = table("source(label='$label')",'',@rows) . table('omit','',"flag=$v");
    return ('Copy one dataset into a WORK subdirectory and verify its label, row count, and index',
        $setup . <<"SAS", "$count:$label:key:0");
proc datasets library=work nolist;
    modify \@id\@_source;
    index create key / unique;
quit;
data _null_;
    length location \$1024;
    location=dcreate('\@id\@_copy',pathname('WORK'));
    call symputx('mcp_copy_path',location,'G');
run;
libname \@id\@ "%superq(mcp_copy_path)";
proc copy in=work out=\@id\@ memtype=data;
    select \@id\@_source;
run;
proc sql noprint;
    select cats(nobs,':',memlabel) into :mcp_copy_meta trimmed
        from dictionary.tables where libname=upcase('\@id\@') and memname=upcase('\@id\@_source');
    select cats(lowcase(indxname),':',exist('\@id\@.\@id\@_omit')) into :mcp_copy_idx trimmed
        from dictionary.indexes where libname=upcase('\@id\@') and memname=upcase('\@id\@_source');
quit;
%let mcp_observed=&mcp_copy_meta:&mcp_copy_idx;
libname \@id\@ clear;
SAS
});

$family->('open_where_and_fetchobs_named_fields', 'SAS Functions by Example', sub {
    my ($shape,$v) = @_;
    my $grp = 1+$shape;
    my $first = "start$v";
    my $last = "end$v";
    my @rows = ("grp=$grp; text='$first'; value=$v", "grp=9; text='skip'; value=400",
        "grp=$grp; text='$last'; value=".($v+5));
    return ('Read a filtered data handle by logical observation number and typed variable name',
        table('source','length text $20;',@rows) . <<"SAS", "$last:".($v+5)."~$first:$v");
data _null_;
    length actual \$120;
    handle=open('work.\@id\@_source(where=(grp=$grp))','i');
    col=varnum(handle,'text');
    num=varnum(handle,'value');
    do i=2 to 1 by -1;
        status=fetchobs(handle,i);
        if status=0 then actual=catx('~',actual,cats(getvarc(handle,col),':',getvarn(handle,num)));
    end;
    status=close(handle);
    call symputx('mcp_observed',actual,'G');
run;
SAS
});

$family->('prxnext_finds_all_nonoverlapping_matches', $tips, sub {
    my ($shape,$v) = @_;
    my @parts = map { $_%2 ? " k-".($v*10+$_)." " : " noise$_ " } 0..2*$shape+2;
    my $text = join '',@parts;
    my @hits;
    while ($text =~ /k-\d+/g) { push @hits, ($-[0]+1).":$&"; }
    return ('Identify each match and its position in a single left-to-right scan',
        table('source','length text $120;','text='.lit($text)) . <<'SAS' .
data work.@id@_matches;
    set work.@id@_source;
    length token $12;
    pattern=prxparse('/k-[0-9]+/');
    start=1;
    stop=lengthn(text);
    call prxnext(pattern,start,stop,text,position,n);
    do while (position>0);
        token=substr(text,position,n);
        output;
        call prxnext(pattern,start,stop,text,position,n);
    end;
run;
SAS
        collect('matches',q{cats(position,':',token)},'position'), join('~',@hits));
});

$family->('translate_repeated_punctuation_mapping',
    'Applied Statistics and the SAS Programming Language, Fourth Edition', sub {
    my ($shape,$v) = @_;
    my @samples = ("a!b!$v", "item&part $v", "%dose; $v", "peak!;end$v");
    my $original = $samples[$shape];
    (my $expected = $original) =~ tr/!&%;/._:+/;
    return ('Translate punctuation one byte at a time without reinterpreting macro markers',
        assigned('translate('.lit($original).",'._:+','!&%;')"), $expected);
});

$family->('macro_keyword_defaults_and_masked_overrides',
    'SAS Macro Programming Made Easy, Second Edition', sub {
    my ($shape,$v) = @_;
    my @overrides = ('', 'label=%nrstr(batch&site)', 'tag=secondary', 'tag=extra,label=%nrstr(%label,site)');
    my @labels = ('default&site','batch&site','default&site','%label,site');
    my @tags = ('base','base','secondary','extra');
    return ('Apply keyword defaults and preserve punctuation in explicit macro arguments', <<"SAS", "$labels[$shape]:$tags[$shape]:$v");
%macro \@id\@probe(label=%nrstr(default&site),tag=base);
    %let mcp_observed=%superq(label):%superq(tag):$v;
%mend;
%\@id\@probe($overrides[$shape]);
SAS
});

$family->('cntlin_start_and_end_exclusion_boundaries', $formats, sub {
    my ($shape,$v) = @_;
    my ($lo,$hi) = (10*$v,10*$v+4);
    my ($start_excluded,$end_excluded) = ($shape&1,($shape>>1)&1);
    my @values = ($lo-1,$lo,$lo+1,$hi-1,$hi,$hi+1);
    my @rows = map { "value=$_" } @values;
    my @expected = map {
        my $match = $_ >= $lo+$start_excluded && $_ <= $hi-$end_excluded;
        "$_:".($match ? 'inside' : 'outside');
    } @values;
    my ($sexcl,$eexcl) = map { $_ ? 'Y' : 'N' } ($start_excluded,$end_excluded);
    my $setup = table('rules','length fmtname $32 start end $12 label $12 type hlo sexcl eexcl $1;',
        "fmtname='\@id\@range'; type='N'; start='$lo'; end='$hi'; label='inside'; hlo=' '; sexcl='$sexcl'; eexcl='$eexcl'",
        "fmtname='\@id\@range'; type='N'; start=' '; end=' '; label='outside'; hlo='O'; sexcl='N'; eexcl='N'");
    return ('Check included and excluded endpoints in a CNTLIN format',
        $setup . table('points','',@rows) . <<"SAS" . collect('result',q{cats(value,':',category)},'value'), join('~',@expected));
proc format cntlin=work.\@id\@_rules;
run;
data work.\@id\@_result;
    set work.\@id\@_points;
    length category \$12;
    category=put(value,\@id\@range.);
run;
SAS
});

$family->('tabulate_preloadfmt_prints_empty_classes', 'PROC TABULATE by Example', sub {
    my ($shape,$v) = @_;
    my $a = 10+$shape+$v;
    my $b = 20+$v;
    my $setup = table('input','',"grp=1; amount=$a","grp=3; amount=$b","grp=3; amount=1");
    return ('Show a formatted category that has no observations',
        $setup . <<'SAS' . collect('report',q{cats(grp,':',coalesce(amount_sum,0))},'grp'), "1:$a~2:0~3:".($b+1));
proc format;
    value @id@tier 1='early' 2='middle' 3='late';
run;
proc tabulate data=work.@id@_input out=work.@id@_report;
    class grp / preloadfmt;
    format grp @id@tier.;
    var amount;
    table grp, amount*sum / printmiss;
run;
SAS
});

$family->('summary_classdata_exclusive_includes_empty_groups',
    'SAS Guide to Report Writing Examples, Second Edition', sub {
    my ($shape,$v) = @_;
    my $key = $shape+3;
    my $setup = table('input','',"grp=1; amount=$v","grp=1; amount=2",
        "grp=$key; amount=4","grp=99; amount=999")
        . table('allowed','',"grp=1","grp=2","grp=$key");
    my $expected = '1:2:'.($v+2)."~2:0:0~$key:1:4~99:0:0";
    return ('Filter unlisted observations and retain their empty class level with COMPLETETYPES',
        $setup . <<'SAS' . collect('summary',q{cats(grp,':',_freq_,':',coalesce(weight,0))},'grp'), $expected);
proc summary data=work.@id@_input classdata=work.@id@_allowed exclusive completetypes nway;
    class grp;
    var amount;
    output out=work.@id@_summary sum=weight;
run;
SAS
});

$family->('sql_outer_union_corr_retains_unshared_columns', $sql, sub {
    my ($shape,$v) = @_;
    my $tag = "site$shape";
    my $setup = table('left','',"seq=1; key=$v; amount=5","seq=2; key=$v; amount=7")
        . table('right','length tag $12;',"tag='$tag'; key=$v; seq=3");
    return ('Align shared columns by name and retain the fields unique to each source',
        $setup . <<'SAS' .
proc sql;
    create table work.@id@_combined as
    select seq,key,amount from work.@id@_left
    outer union corr
    select tag,key,seq from work.@id@_right;
quit;
SAS
        collect('combined',q{cats(seq,':',key,':',amount,':',coalescec(tag,'none'))},'seq'),
        "1:$v:5:none~2:$v:7:none~3:$v:.:$tag");
});

$family->('sql_remerge_group_totals_with_detail_rows', $sql, sub {
    my ($shape,$v) = @_;
    my @outside = (6+$shape,11,8+$shape);
    my @inside = ($v,2*$v,3*$v+1,$v+4);
    my (@rows,@expected);
    for my $group (1..2) {
        my @values = $group==1 ? @inside : @outside;
        my $total = sum(@values);
        for my $i (0..$#values) {
            my $id = $i+10*$group;
            push @rows, "id=$id; grp=$group; amount=$values[$i]";
            push @expected, "$id:".scalar(@values).':'.(@values*$values[$i]-$total);
        }
    }
    return ('Return original rows carrying their group counts and centered values',
        table('input','',reverse @rows) . <<'SAS' .
proc sql;
    create table work.@id@_remerged as
    select id, count(*) as n, count(*)*amount-sum(amount) as centered
    from work.@id@_input group by grp;
quit;
SAS
        collect('remerged',q{cats(id,':',n,':',centered)},'id'), join('~',@expected));
});

sub choose {
    my ($n,$k) = @_;
    return 0 if $k<0 || $k>$n;
    my $answer = 1;
    $answer = $answer*($n-$_+1)/$_ for 1..$k;
    return $answer;
}

$family->('univariate_exact_sign_test_with_zero_differences', $base, sub {
    my ($shape,$v) = @_;
    my ($positive,$negative) = (3+$shape,1+$v);
    my @rows = ((("value=".($v+1)) x $positive),
        (("value=".($v-2)) x $negative), ("value=$v") x 2);
    my $n = $positive+$negative;
    my $small = $positive<$negative ? $positive : $negative;
    my $tail = 2*sum(map { choose($n,$_) } 0..$small)/2**$n;
    $tail=1 if $tail>1;
    return ('Exclude zero differences and verify the exact two-sided sign-test probability',
        table('input','',@rows) . <<"SAS", int(1000000*$tail+.5));
proc univariate data=work.\@id\@_input mu0=$v noprint;
    var value;
    output out=work.\@id\@_sign probm=probability;
run;
proc sql noprint;
    select round(1000000*probability) into :mcp_observed trimmed from work.\@id\@_sign;
quit;
SAS
});

$family->('ttest_two_observation_exact_half_confidence_interval', $handbook, sub {
    my ($shape,$v) = @_;
    my ($mean,$halfwidth) = (5*$v,$shape+1);
    my ($lo,$hi)=($mean-$halfwidth,$mean+$halfwidth);
    return ('Check the mean and exact 50% Student interval for two observations',
        table('sample','',"value=$lo","value=$hi") . <<'SAS' .
ods output ConfLimits=work.@id@_ci;
proc ttest data=work.@id@_sample alpha=0.5;
    var value;
run;
ods output close;
SAS
        collect('ci',q{cats(round(mean),':',round(lowerclmean),':',round(upperclmean))},'mean'), "$mean:$lo:$hi");
});

$family->('glm_type_three_f_from_balanced_group_variation',
    'Multiple Comparisons and Multiple Tests Using SAS', sub {
    my ($shape,$v) = @_;
    my @centers=(10+$v,15+2*$v,30+$v+$shape);
    my $n=3+$shape;
    my @noise=map {2*$_-$n-1} 1..$n;
    my $mean=sum(@centers)/@centers;
    my $between=$n*sum(map {($_-$mean)**2} @centers);
    my $within=@centers*sum(map {$_**2} @noise);
    my $f=($between/(@centers-1))/($within/(@centers*($n-1)));
    my @rows;
    for my $i (0..$#centers) {
        push @rows, map { "grp=$i; y=".($centers[$i]+$_) } @noise;
    }
    return ('Check the Type III group F statistic from independent sums of squares',
        table('input','',@rows) . <<'SAS', int(10000*$f+.5));
proc glm data=work.@id@_input outstat=work.@id@_stats noprint;
    class grp;
    model y=grp;
quit;
proc sql noprint;
    select round(10000*f) into :mcp_observed trimmed
        from work.@id@_stats where upcase(_type_)='SS3' and upcase(_source_)='GRP';
quit;
SAS
});

$family->('freq_exact_fisher_two_sided_probability', $clinical_stats, sub {
    my ($shape,$v) = @_;
    my ($a,$b,$c,$d)=(2+$v,3+$shape,7+$shape,3+$v);
    my ($r,$k,$n)=($a+$b,$a+$c,$a+$b+$c+$d);
    my $observed=choose($k,$a)*choose($n-$k,$r-$a);
    my $tail=sum(grep {$_ <= $observed+1e-8} map {choose($k,$_)*choose($n-$k,$r-$_)} 0..$r);
    my $probability=$tail/choose($n,$r);
    my $setup=table('input','',"g=1; y=1; n=$a","g=1; y=2; n=$b",
        "g=2; y=1; n=$c","g=2; y=2; n=$d");
    return ('Check the exact Fisher test by enumerating the fixed-margin hypergeometric probabilities',
        $setup . <<'SAS', int(1000000*$probability+.5));
ods output FishersExact=work.@id@_fisher;
proc freq data=work.@id@_input;
    tables g*y / fisher;
    weight n;
run;
ods output close;
proc sql noprint;
    select round(1000000*nvalue1) into :mcp_observed trimmed from work.@id@_fisher
    where upcase(name1)='XP2_FISH';
quit;
SAS
});

sub midranks {
    my ($values) = @_;
    my @ordered=sort {$values->[$a]<=>$values->[$b]} 0..$#$values;
    my @rank;
    my $first=0;
    while ($first<@ordered) {
        my $last=$first;
        ++$last while $last+1<@ordered && $values->[$ordered[$last+1]]==$values->[$ordered[$first]];
        $rank[$ordered[$_]]=1+($first+$last)/2 for $first..$last;
        $first=$last+1;
    }
    return @rank;
}

$family->('npar1way_three_group_kruskal_wallis_with_ties', $handbook, sub {
    my ($shape,$v) = @_;
    my @group = (1,1,1,2,2,2,3,3,3);
    my @value = map {$_+$v} (1,2,3+$shape,2,4,5+$shape,3,5,6+$shape);
    my @rank = midranks(\@value);
    my (%ranks,%ties);
    for my $i (0..$#group) {
        $ranks{$group[$i]} += $rank[$i];
        ++$ties{$value[$i]};
    }
    my $n=@group;
    my $raw=12/($n*($n+1))*sum(map {$_**2/3} values %ranks)-3*($n+1);
    my $correction=1-sum(map {$_**3-$_} values %ties)/($n**3-$n);
    my @rows=map {"grp=$group[$_]; value=$value[$_]"} 0..$#group;
    return ('Verify the three-group rank statistic with the tie correction',
        table('input','',@rows) . <<'SAS', int(10000*$raw/$correction+.5));
proc npar1way data=work.@id@_input wilcoxon noprint;
    class grp;
    var value;
    output out=work.@id@_kw wilcoxon;
run;
proc sql noprint;
    select round(10000*_kw_) into :mcp_observed trimmed from work.@id@_kw;
quit;
SAS
});

$family->('glm_item_store_plm_heldout_predictions',
    'Applied Multivariate Statistics with SAS Software, Second Edition', sub {
    my ($shape,$v)=@_;
    my ($a,$b)=(10*$v,$shape+2);
    my @train=map { my $y=$a+$b*$_; ("x=$_; y=".($y-1),"x=$_; y=".($y+1)) } 1..4;
    my @test=(-2-$shape,0,8+$v);
    my $setup=table('training','',@train).table('heldout','',map {"x=$_"} @test);
    my $expected=join '~',map {"$_:".($a+$b*$_)} @test;
    return ('Store a fitted model and score held-out observations in a separate procedure',
        $setup . <<'SAS' . collect('prediction',q{cats(x,':',round(predicted))},'x'), $expected);
proc glm data=work.@id@_training noprint;
    model y=x;
    store out=work.@id@_fit;
quit;
proc plm restore=work.@id@_fit;
    score data=work.@id@_heldout out=work.@id@_prediction predicted;
run;
SAS
});

$family->('lifetest_logrank_risk_sets_with_tied_events', $clinical_stats, sub {
    my ($shape,$v)=@_;
    my @spec = ([1,1,1],[1,1,1],[1,2,0],[1,2,1],[1,3,0],[1,4,1],[1,5+$shape,1],
        [2,1,0],[2,1,1],[2,2,0],[2,3,1],[2,3,1],[2,5,0],[2,6+$shape,1]);
    my %times;
    $times{$_->[1]}=1 for @spec;
    my ($u,$variance)=(0,0);
    for my $time (sort {$a<=>$b} keys %times) {
        my $risk1=grep {$_->[0]==1 && $_->[1]>=$time} @spec;
        my $total_risk=grep {$_->[1]>=$time} @spec;
        my $event1=grep {$_->[0]==1 && $_->[1]==$time && $_->[2]} @spec;
        my $events=grep {$_->[1]==$time && $_->[2]} @spec;
        $u += $event1-$risk1*$events/$total_risk;
        if ($total_risk>1) {
            $variance += $risk1*($total_risk-$risk1)*$events*($total_risk-$events)/
                ($total_risk**2*($total_risk-1));
        }
    }
    my @rows=map {"grp=$_->[0]; time=".($_->[1]+$v)."; event=$_->[2]"} @spec;
    return ('Verify the log-rank statistic from at-risk counts, tied events, and censoring',
        table('input','',@rows) . <<'SAS', int(10000*$u**2/$variance+.5));
ods output HomTests=work.@id@_logrank;
proc lifetest data=work.@id@_input;
    time time*event(0);
    strata grp / test=logrank;
run;
ods output close;
proc sql noprint;
    select round(10000*chisq) into :mcp_observed trimmed from work.@id@_logrank
    where upcase(test)='LOG-RANK';
quit;
SAS
});

$family->('corr_spearman_midranks_with_tied_scores', $handbook, sub {
    my ($shape,$v)=@_;
    my @x=(1,1,3,4,5,6,6);
    my @y=(6,5-$shape,5,5,3+$shape,3,1);
    my @xr=midranks(\@x);
    my @yr=midranks(\@y);
    my $middle=(@x+1)/2;
    my $numerator=sum(map {($xr[$_]-$middle)*($yr[$_]-$middle)} 0..$#x);
    my $rho=$numerator/sqrt(sum(map {($_-$middle)**2} @xr)*sum(map {($_-$middle)**2} @yr));
    my $expected=($rho<0?-1:1)*int(abs($rho)*100000+.5);
    my @rows=map {"x=".($x[$_]+$v)."; y=$y[$_]"} 0..$#x;
    return ('Compute Spearman correlation independently using midranks for ties',
        table('input','',@rows) . <<'SAS', $expected);
proc corr data=work.@id@_input spearman outs=work.@id@_corr noprint;
    var x y;
run;
proc sql noprint;
    select round(100000*y) into :mcp_observed trimmed from work.@id@_corr
    where upcase(_type_)='CORR' and upcase(_name_)='X';
quit;
SAS
});

$family->('transpose_let_keeps_last_duplicate_within_group',
    'Analysis of Clinical Trials Using SAS A Practical Guide', sub {
    my ($shape,$v)=@_;
    my @labels=qw(A B);
    my $duplicate=$labels[$shape%2];
    my (@rows,@expected);
    for my $grp (1..2) {
        my %amount=(A=>10*$v+$grp,B=>20*$v+$grp);
        push @rows,map {"grp=$grp; id='$_'; value=$amount{$_}"} @labels;
        $amount{$duplicate}=100+$shape+$v+$grp;
        push @rows,"grp=$grp; id='$duplicate'; value=$amount{$duplicate}";
        push @expected,"$grp:$amount{A}:$amount{B}";
    }
    return ('Verify which repeated ID wins when PROC TRANSPOSE runs with LET',
        table('input','length id $1;',@rows) . <<'SAS' . collect('wide',q{cats(grp,':',A,':',B)},'grp'), join('~',@expected));
proc transpose data=work.@id@_input out=work.@id@_wide let;
    by grp;
    id id;
    var value;
run;
SAS
});

die 'Expected 500 original SAS book-inspired programs' unless @$cases == 500;
return $cases;
