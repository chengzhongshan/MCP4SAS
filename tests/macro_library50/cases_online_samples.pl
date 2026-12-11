use strict;
use warnings;
use File::Basename qw(dirname);
use lib dirname(__FILE__);
use List::Util qw(sum);
use POSIX qw(floor);
use SAS_Macro_Cases;

my ($cases, $record) = SAS_Macro_Cases::catalog(601);

# These fixtures use original data and independent Perl oracles. Sample titles
# identify the techniques consulted when designing each family.
sub sample_family {
    my ($technique, $reference, $make) = @_;
    for my $variant (1 .. 5) {
        for my $shape (0 .. 3) {
            my ($title, $program, $expected) = $make->($shape, $variant);
            $record->('', "$title (input $variant)", $program, $expected,
                technique => $technique, reference => "$reference.txt");
        }
    }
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

my $external = 'Reading External Data Files Using SAS Examples Handbook';
my $functions = 'SAS Functions by Example';
my $cleaning = "Cody's Data Cleaning Techniques Using SAS Software";
my $sql = 'The Essential PROC SQL Handbook for SAS Users';
my $combine = 'Combining and Modifying SAS Data Sets Examples, Version 6, First Edition';
my $ods = 'Output Delivery System The Basics';

sample_family('multi_character_dsd', 'SAS Programming by Example', sub {
    my ($shape, $v) = @_;
    my @tests = (
        ['::', qq{${v}::"batch::A"::10}, 'batch::A', 10],
        ['||', qq{$v||||20}, '<empty>', 20],
        ['=>', qq{$v=>"row ""Q"""=>30}, 'row "Q"', 30],
        ['##', qq{$v##item$v##}, "item$v", '.'],
    );
    my ($separator, $line, $label, $value) = @{$tests[$shape]};
    return ('Read a quoted or empty field with a multi-character delimiter', <<"SAS" . collect('parsed', q{cats(id,':',coalescec(label,'<empty>'),':',value)}, 'id'), "$v:$label:$value");
data work.\@id\@_parsed;
    infile datalines dsd dlmstr='$separator' truncover;
    length label \$40;
    input id label :\$40. value;
    datalines;
$line
;
run;
SAS
});

sample_family('literal_column_pointer', $external, sub {
    my ($shape, $v) = @_;
    my @badges = ('rate=', 'cost:', 'score@', 'n!');
    my @prefixes = ('header', 'x median', 'row details', 'n notice');
    my ($tag, $prefix) = ($badges[$shape], $prefixes[$shape]);
    my $n = ($shape % 2 ? -1 : 1) * ($v * 10 + $shape + .5);
    return ('Skip textual fields with a literal INPUT pointer', <<"SAS" . collect('parsed', q{cats(id,':',amount)}, 'id'), "$v:$n");
data work.\@id\@_parsed;
    infile datalines truncover;
    input id \@'$tag' amount :best32.;
    datalines;
$v $prefix $tag$n ignored
;
run;
SAS
});

sample_family('bounded_trailing_hold', $external, sub {
    my ($shape, $v) = @_;
    my @physical = ('99 90', "$v " . ($v+1), ($v+2) . ' ' . ($v+3) . ' ' . ($v+4), ($v+5) . ' ' . ($v+6), '98 90');
    my @ranges = ([2,2], [2,3], [3,4], [4,4]);
    my ($first, $last) = @{$ranges[$shape]};
    my @expected = split ' ', join ' ', @physical[$first-1 .. $last-1];
    my $data = join "\n", @physical;
    return ('Hold multiple values per physical record within FIRSTOBS and OBS', <<"SAS" . collect('parsed', 'reading', 'ordinal'), join('~', @expected));
data work.\@id\@_parsed;
    infile datalines firstobs=$first obs=$last;
    input reading @@;
    ordinal=_n_;
    datalines;
$data
;
run;
SAS
});

sample_family('short_fixed_columns', $external, sub {
    my ($shape, $v) = @_;
    my @fields = (['ABCDE', 10+$v], ['AB', '.'], ['ABCDE', $v], ['', '.']);
    my ($text, $number) = @{$fields[$shape]};
    my $line = "${v}:$text";
    $line .= sprintf('%4s',$number) if $number ne '.';
    my $display = length($text) ? $text : '<empty>';
    return ('Read fixed-position fields without borrowing the next short record', <<"SAS" . collect('parsed', q{cats(id,':',coalescec(label,'<empty>'),':',amount)}, 'id'), "$v:$display:$number~9:PAD:99");
data work.\@id\@_parsed;
    infile datalines truncover;
    input id 1. \@3 label \$char5. \@8 amount 4.;
    datalines;
$line
9:PAD    99
;
run;
SAS
});

sample_family('actual_record_length', $external, sub {
    my ($shape, $v) = @_;
    my @body = ("alpha$v", "a  b$v", "note; $v", "x-y:$v");
    my $text = $body[$shape];
    my $len = length $text;
    my $line = lit($text);
    my $visible = $text;
    $visible =~ tr/ /_/;
    return ('Read the actual physical width into a varying character field', <<"SAS" . collect('parsed', q{cats(width,':',translate(strip(reading),'_',' '))}, 'width'), "$len:$visible");
filename samples temp;
data _null_;
    file samples;
    put 'skip me';
    put $line;
run;
data work.\@id\@_parsed;
    infile samples firstobs=2 length=raw_width truncover;
    input reading \$varying80. raw_width;
    width=raw_width;
run;
filename samples clear;
SAS
});

sample_family('quiet_conversion_status', $cleaning, sub {
    my ($shape, $v) = @_;
    my @raw = ("-${v}.5", "${v}x", '.A', "${v}E2");
    my @converted = (-$v-.5, '.', 'A', 100*$v);
    return ('Keep the DATA step error flag clear during informatted conversion', <<"SAS" . collect('parsed', q{cats(number,':',conversion_error,':',sequence)}, 'sequence'), "$converted[$shape]:0:$v");
data work.\@id\@_parsed;
    raw='$raw[$shape]';
    number=input(raw,?? best32.);
    conversion_error=_error_;
    sequence=$v;
run;
SAS
});

sample_family('quoted_scan_slots', $functions, sub {
    my ($shape, $v) = @_;
    my @data = (
        [qq{left|"inside|$v"|right}, 2, "inside|$v", 3],
        ["left||right$v", 2, '<empty>', 3],
        [qq{"left|$v"|right}, -2, "left|$v", 2],
        ["left$v|right|", 3, '<empty>', 3],
    );
    my ($raw, $position, $expected, $slots) = @{$data[$shape]};
    my $value = lit($raw);
    return ('Scan quoted tokens while preserving empty delimiter positions', assigned(<<"SAS"), "$slots:$expected");
cats(countw($value,'|','qm'),':',coalescec(dequote(scan($value,$position,'|','qm')),'<empty>'))
SAS
});

sample_family('verify_and_suffix', $cleaning, sub {
    my ($shape, $v) = @_;
    my @tests = (["AA${v}X$v", 'A0123456789'], ["${v}ZZ", '0123456789'], ["AA$v", 'A0123456789'], ["AA-$v", 'A0123456789']);
    my ($raw, $allow) = @{$tests[$shape]};
    my ($pos, $suffix) = (0, '<valid>');
    for my $i (0 .. length($raw)-1) {
        next if index($allow, substr($raw,$i,1)) >= 0;
        ($pos, $suffix) = ($i+1, substr($raw,$i));
        last;
    }
    return ('Preserve the invalid suffix identified by VERIFY', <<"SAS", "$pos:$suffix");
data _null_;
    length suffix \$40;
    source='$raw';
    p=verify(source,'$allow');
    if p then suffix=substr(source,p);
    else suffix='<valid>';
    call symputx('mcp_observed',cats(p,':',suffix),'G');
run;
SAS
});

sample_family('compress_keep_classes', $functions, sub {
    my ($shape, $v) = @_;
    my $raw = "A$v-b! " . ($v*2) . '_C';
    my @modes = ('kd','ka','kad','das');
    my @regexp = (qr/[^0-9]/, qr/[^A-Za-z]/, qr/[^A-Za-z0-9]/, qr/[A-Za-z0-9\s]/);
    my $expected = $raw;
    $expected =~ s/$regexp[$shape]//g;
    return ('Apply COMPRESS character classes with keep or remove semantics', assigned("compress('$raw',,'$modes[$shape]')"), $expected);
});

sample_family('shifted_fiscal_alignment', 'Forecasting Examples for Business and Economics Using SAS', sub {
    my ($shape, $v) = @_;
    my $year = 2019 + $v;
    my @dates = ("30jun$year", "01jul$year", "01jan$year", "31dec$year");
    my @alignment = ('beginning','end','end','beginning');
    my @delta = (0,0,1,-1);
    my @expected = (sprintf('%04d-07-01',$year-1), sprintf('%04d-06-30',$year+1), sprintf('%04d-06-30',$year+1), sprintf('%04d-07-01',$year-1));
    return ('Align a shifted fiscal year at the beginning or end', assigned("put(intnx('year.7','$dates[$shape]'d,$delta[$shape],'$alignment[$shape]'),yymmdd10.)"), $expected[$shape]);
});

sample_family('monday_week_boundaries', $functions, sub {
    my ($shape, $v) = @_;
    my @intervals = ([$v,$v+6], [7*$v-1,7*$v], [7*$v+2,1], [-7*$v-1,-7*$v]);
    my ($from, $to) = @{$intervals[$shape]};
    my $expected = floor($to/7)-floor($from/7);
    return ('Count Monday week boundaries across positive and negative offsets', assigned("intck('week.2','01jan2024'd+($from),'01jan2024'd+($to),'discrete')"), "$expected");
});

sample_family('notsorted_run_total', $combine, sub {
    my ($shape, $v) = @_;
    my @groups = ([qw(A A B A)], [qw(B A A B B)], [qw(C C A C A A)], [qw(B A C B A)]);
    my (@data, @expected);
    my ($run, $total) = (0,0);
    for my $i (0 .. $#{$groups[$shape]}) {
        my $g = $groups[$shape][$i];
        my $amount = $v+$i;
        if ($i == 0 || $g ne $groups[$shape][$i-1]) { ++$run; $total=0; }
        $total += $amount;
        if ($i == $#{$groups[$shape]} || $g ne $groups[$shape][$i+1]) { push @expected, "$run:$g:$total"; }
        push @data, "group='$g'; value=$amount";
    }
    my $input = table('input', 'length group $1;', @data);
    return ('Summarize contiguous runs while repeating a group later', $input . <<'SAS' . collect('runs', q{cats(run_id,':',group,':',total)}, 'run_id'), join('~', @expected));
data work.@id@_runs;
    set work.@id@_input;
    by group notsorted;
    if first.group then do; run_id+1; total=0; end;
    total+value;
    if last.group then output;
run;
SAS
});

sample_family('conditional_lag_queue', $combine, sub {
    my ($shape, $v) = @_;
    my @masks = ([1,0,1,1,0], [0,0,1,0,1], [1,1,1,0,1], [1,0,0,0,1]);
    my (@input, @expected);
    my $queued = '.';
    for my $i (0..4) {
        my $value=$v*10+$i;
        my $mask=$masks[$shape][$i];
        push @expected, $mask ? $queued : '.';
        $queued=$value if $mask;
        push @input, "seq=$i; value=$value; selected=$mask";
    }
    return ('Advance a conditional LAG queue only on selected rows', table('input','',@input) . <<'SAS' . collect('lagged','prior','seq'), join('~',@expected));
data work.@id@_lagged;
    set work.@id@_input;
    if selected then prior=lag(value);
run;
SAS
});

for my $intersection (0, 1) {
    my $technique = $intersection ? 'intersect_corresponding_columns' : 'except_corresponding_columns';
    sample_family($technique, $sql, sub {
        my ($shape, $v) = @_;
        my @pairs = ([[0,1,1,2],[1,3]], [[1,3],[0,1,1,3]], [[0,0,2],[2,4]], [[1,2,4],[0,2]]);
        my ($left, $right) = @{$pairs[$shape]};
        my %right = map { $_ => 1 } @$right;
        my %selected = map { ($v+$_) => 1 } grep { $intersection ? $right{$_} : !$right{$_} } @$left;
        my @expected = sort { $a <=> $b } keys %selected;
        my $op = $intersection ? 'intersect' : 'except';
        my $setup = table('left', '', map { 'amount=40; person=' . ($v+$_) } @$left) .
            table('right', '', map { 'note=60; person=' . ($v+$_) } @$right);
        return ("Align a set operation by common name with $op CORR", $setup . <<"SAS" . collect('output','person','person'), join('~', @expected));
proc sql;
    create table work.\@id\@_output as
    select amount,person from work.\@id\@_left
    $op corr
    select person,note from work.\@id\@_right;
quit;
SAS
    });
}

sample_family('union_all_corresponding', 'PROC SQL Beyond the Basics Using SAS', sub {
    my ($shape, $v) = @_;
    my @left = ([$v+1,2], [$v,3+$shape], [$v,3+$shape]);
    my @right = ([$v+1,2], [$v+2,$shape], [$v,9]);
    my @rows = sort { $a->[0] <=> $b->[0] || $a->[1] <=> $b->[1] } (@left,@right);
    my @expected = map { join(':',@$_) } @rows;
    my $setup = table('left', '', map { "id=$_->[0]; quantity=$_->[1]; flag=1" } @left) .
        table('right', '', map { "quantity=$_->[1]; id=$_->[0]; other=7" } @right);
    return ('Keep duplicates after aligning reordered UNION ALL CORR columns', $setup . <<'SAS' . collect('output', q{cats(id,':',quantity)}, 'id,quantity'), join('~',@expected));
proc sql;
    create table work.@id@_output as
    select id,quantity,flag from work.@id@_left
    union all corr
    select quantity,id,other from work.@id@_right;
quit;
SAS
});

sample_family('composite_not_exists', $sql, sub {
    my ($shape, $v) = @_;
    my @left = ([$v,'A'], [$v,'B'], [$v+1,'A'], [$v+1,'B']);
    my @excluded = ([0,3],[1],[1,2],[2,3]);
    my @right = @left[@{$excluded[$shape]}];
    my %excluded = map { $_ => 1 } @{$excluded[$shape]};
    my @expected = map { join(':',@{$left[$_]}) } grep { !$excluded{$_} } 0..$#left;
    my $setup = table('left','length group $1;',map { "id=$_->[0]; group='$_->[1]'" } @left) .
        table('right','length group $1;',map { "id=$_->[0]; group='$_->[1]'" } @right);
    return ('Apply a correlated exclusion on a two-column key', $setup . <<'SAS' . collect('output', q{cats(id,':',group)}, 'id,group'), join('~',@expected));
proc sql;
    create table work.@id@_output as
    select a.id,a.group from work.@id@_left as a
    where not exists (
        select * from work.@id@_right as b where a.id=b.id and a.group=b.group
    );
quit;
SAS
});

sample_family('coalescec_with_rejected_sentinel', 'PROC SQL Beyond the Basics Using SAS', sub {
    my ($shape, $v) = @_;
    my @input = (["primary$v","backup$v"], ['UNKNOWN',"backup$v"], ["", "alt $v"], ['unknown','']);
    my ($first, $second) = @{$input[$shape]};
    my $expected = ($first ne '' && uc($first) ne 'UNKNOWN') ? $first : ($second || "unassigned$v");
    my $setup = table('input','length raw fallback $30;', 'raw=' . lit($first) . '; fallback=' . lit($second));
    return ('Use character fallback after excluding a nonblank sentinel', $setup . <<"SAS", $expected);
proc sql noprint;
    select coalescec(case when upcase(raw)='UNKNOWN' then ' ' else raw end, fallback, 'unassigned$v')
        into :mcp_observed trimmed from work.\@id\@_input;
quit;
SAS
});

sample_family('informat_special_default', $cleaning, sub {
    my ($shape, $v) = @_;
    my @raw = ("oK$v", "NO$v", "other$v", "WAIT$v");
    my @expected = (10+$v, -$v, 'U', 'P');
    return ('Map incoming labels through a case-folded numeric informat', <<"SAS", "$expected[$shape]");
proc format;
    invalue i\@id\@x (upcase) 'OK$v'=$expected[0] 'NO$v'=$expected[1] 'WAIT$v'=.P other=.U;
run;
data _null_;
    call symputx('mcp_observed',put(input('$raw[$shape]',i\@id\@x.),best32.),'G');
run;
SAS
});

sample_family('cntlout_to_renamed_cntlin', 'The Power of PROC FORMAT', sub {
    my ($shape, $v) = @_;
    my @values = (0, $v, $v+1, $v+7);
    my @expected = ("lower $v", "upper $v", "upper $v", "outside $v");
    my $value=$values[$shape];
    my $end=$v+1;
    return ('Export and reimport control rows with a different format name', <<"SAS", "$expected[$shape]|$expected[$shape]");
proc format library=work;
    value f\@id\@a 0-<$v="lower $v" $v-$end="upper $v" other="outside $v";
run;
proc format library=work cntlout=work.\@id\@_control;
    select f\@id\@a;
run;
data work.\@id\@_control;
    set work.\@id\@_control;
    fmtname='f\@id\@b';
run;
proc format library=work cntlin=work.\@id\@_control;
run;
data _null_;
    call symputx('mcp_observed',catx('|',put($value,f\@id\@a.),put($value,f\@id\@b.)),'G');
run;
SAS
});

sample_family('tabulate_all_nested_totals', 'PROC TABULATE by Example', sub {
    my ($shape, $v) = @_;
    my @patterns = ([qw(AX AX AY BY)], [qw(AX BY BX BX)], [qw(AY BY AX BX)], [qw(AY AY BX BY)]);
    my (%total, @input);
    for my $i (0..$#{$patterns[$shape]}) {
        my ($group, $band) = split //, $patterns[$shape][$i];
        my $amount = $v+$i;
        $total{"$group:"} += $amount;
        $total{"$group:$band"} += $amount;
        push @input, "group='$group'; band='$band'; amount=$amount";
    }
    my @expected = map { my $key=$_; $key =~ s/:$/:ALL/; "$key:$total{$_}" } sort keys %total;
    return ('Check detailed cells and nested ALL subtotals together', table('input','length group band $1;',@input) . <<'SAS' . collect('output', q{cats(group,':',coalescec(band,'ALL'),':',amount_sum)}, 'group,band'), join('~',@expected));
proc tabulate data=work.@id@_input out=work.@id@_output;
    class group band;
    var amount;
    table group*(band all), amount*sum;
run;
SAS
});

sample_family('report_weighted_computed_column', $ods, sub {
    my ($shape, $v) = @_;
    my ($u1,$u2) = @{$shape % 2 ? [1,3] : [1,1]};
    my $rate_a=$v+$shape;
    my $rate_b=2*$v+$shape;
    my ($a1,$a2,$b1,$b2)=($u1*$rate_a,$u2*($rate_a+1),$u2*$rate_b,$u1*($rate_b+1));
    my $avg_a=($a1+$a2)/($u1+$u2);
    my $avg_b=($b1+$b2)/($u1+$u2);
    my $setup=table('input','length team $1;',"team='B'; amount=$b1; units=$u2", "team='A'; amount=$a1; units=$u1",
        "team='B'; amount=$b2; units=$u1", "team='A'; amount=$a2; units=$u2");
    my $expected = join('~',join(':','A',$a1+$a2,$u1+$u2,$avg_a),join(':','B',$b1+$b2,$u1+$u2,$avg_b));
    return ('Compute a ratio from grouped report sums', $setup . <<'SAS' . collect('output', q{cats(team,':',amount,':',units,':',unit_avg)}, 'team'), $expected);
proc report data=work.@id@_input nowd out=work.@id@_output;
    column team amount units unit_avg;
    define team / group;
    define amount / analysis sum;
    define units / analysis sum;
    define unit_avg / computed;
    compute unit_avg;
        unit_avg=amount.sum/units.sum;
    endcomp;
run;
SAS
});

sample_family('weighted_sparse_two_way', 'Visualizing Categorical Data', sub {
    my ($shape, $v) = @_;
    my @patterns = ([qw(AX BY BY)], [qw(AY BX BX)], [qw(AX AY BX)], [qw(AY BX BY)]);
    my (%counts,@input);
    for my $i (0..2) {
        my ($team,$status)=split //,$patterns[$shape][$i];
        my $freq=$v+$i;
        $counts{"$team$status"} += $freq;
        push @input,"team='$team'; status='$status'; frequency=$freq";
    }
    my @expected=map { my ($a,$b)=split //; join(':',$a,$b,$counts{$_}//0) } qw(AX AY BX BY);
    return ('Retain zero-frequency cells in a weighted two-way table', table('input','length team status $1;',@input) . <<'SAS' . collect('output', q{cats(team,':',status,':',count)}, 'team,status'), join('~',@expected));
proc freq data=work.@id@_input noprint;
    weight frequency;
    tables team*status / sparse out=work.@id@_output;
run;
SAS
});

sample_family('grouped_two_variable_rank', 'Applied Statistics and the SAS Programming Language, Fourth Edition', sub {
    my ($shape, $v) = @_;
    my (@input,@expected);
    for my $group (1..2) {
        my @x = ($v+$group,$v+$group,$shape+$group,$v+3+$group);
        my @y = ($shape+3,$shape+2,$shape+3,$v+$group);
        for my $i (0..3) {
            my ($x,$y)=($x[$i],$y[$i]);
            my $rx=1+grep { $_>$x } @x;
            my $ry=1+grep { $_>$y } @y;
            my $seq=$v*10+$group*4+$i;
            push @input,"grp=$group; seq=$seq; x=$x; y=$y";
            push @expected,"$seq:$rx:$ry";
        }
    }
    return ('Reset descending rank and tied positions within each BY group', table('input','',@input) . <<'SAS' . collect('output', q{cats(seq,':',rank_x,':',rank_y)}, 'seq'), join('~',@expected));
proc rank data=work.@id@_input out=work.@id@_output descending ties=low;
    by grp;
    var x y;
    ranks rank_x rank_y;
run;
SAS
});

sample_family('pearson_ods_complete_pairs', $ods, sub {
    my ($shape, $v) = @_;
    my @shapes = ([1,3,3,6], [6,4,3,2], [3,7,1,9], [3,3,4,8]);
    my (@input,@x,@y);
    for my $i (0..3) {
        push @x, $v*$i-1;
        push @y, $shapes[$shape][$i]+$v*$i/4;
        push @input, "x=$x[-1]; y=$y[-1]";
    }
    push @input,"x=.; y=$v", "x=$v; y=.";
    my ($mx,$my)=(sum(@x)/@x,sum(@y)/@y);
    my ($cov,$sx,$sy)=(0,0,0);
    for my $i (0..3) {
        $cov+=($x[$i]-$mx)*($y[$i]-$my);
        $sx+=($x[$i]-$mx)**2;
        $sy+=($y[$i]-$my)**2;
    }
    my $expected=$cov/sqrt($sx*$sy);
    return ('Check the ODS correlation row against a complete-pair oracle', table('input','',@input) . <<"SAS", '1');
ods output PearsonCorr=work.\@id\@_corr;
proc corr data=work.\@id\@_input pearson nomiss;
    var x y;
run;
ods output close;
proc sql noprint;
    select count(*) into :mcp_observed trimmed from work.\@id\@_corr where upcase(variable)='X' and abs(y-($expected))<1e-10;
quit;
SAS
});

die 'Expected exactly 500 original online sample-inspired programs' unless @$cases == 500;
return $cases;
