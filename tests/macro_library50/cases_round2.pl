use strict;
use warnings;
use File::Basename qw(dirname);
use lib dirname(__FILE__);
use SAS_Macro_Cases;

my ($cases, $record) = SAS_Macro_Cases::catalog(51);

for my $case (
    ['space delimiter and double quotes', 'Oak  Ash Maple', '', '"Oak" "Ash" "Maple"'],
    ['comma-delimited quoted list', 'r3 r1 r2', ',delim=%str(,)', '"r3","r1","r2"'],
    ['single-quoted tokens with pipe delimiters', 'abc xyz', ',quote=%str(%\'),delim=%str(|)', "'abc'|'xyz'"],
    ['empty list returns an empty expansion', '', '', '[]'],
) {
    my ($title, $list, $options, $expected) = @$case;
    my $expression = "%quotelst($list$options)";
    $expression = "[$expression]" unless length $list;
    $record->('quotelst', $title, "%let mcp_observed=$expression;", $expected);
}

for my $case (
    ['case-insensitive anchored regex retains original case', 'ax Alpha beta a9 B', '^a', 0, 0, 'ax Alpha a9'],
    ['reverse match retains values in input order', 'x9 xA y3 yB', '[0-9]$', 1, 0, 'xA yB'],
    ['matching indexes are one-based even for repeated tokens', 'X k x r', '^x$', 0, 1, '1 3'],
    ['reverse indices include both endpoints', 'Z a A a Z', '^a$', 1, 1, '1 5'],
) {
    my ($title, $list, $pattern, $reverse, $indices, $expected) = @$case;
    $record->('match_elements_in_macro_list', $title, <<"SAS", $expected);
%match_elements_in_macro_list(macro_list=$list,rgx4match=$pattern,reversematch=$reverse,output_idx=$indices,new_macro_list_var=mcp_result);
%let mcp_observed=&mcp_result;
SAS
}

for my $case (
    ['preserve source order and also return alphabetical order', 'pear elm ash', '3 1', 'pear ash|ash pear'],
    ['select one numeric-looking token without coercion', '03 7 001', '3', '001|001'],
    ['repeated indices produce repeated elements in both views', 'dog bat ant', '2 1 2', 'dog bat bat|bat bat dog'],
    ['ignore an out-of-bounds index in a mixed request', 'zebra ibis crane', '5 2', 'ibis|ibis'],
) {
    my ($title, $list, $indices, $expected) = @$case;
    $record->('pull_list_by_idx', $title, <<"SAS", $expected, helpers => ['rank4grps']);
%pull_list_by_idx(list=$list,index4list=$indices,outlist=mcp_unsorted,sorted_outlist=mcp_sorted);
%let mcp_observed=&mcp_unsorted|&mcp_sorted;
SAS
}

for my $case (
    ['alphabetical ranks are attached to source order', 'elm birch pine ash', '%str(,)', '3,2,4,1'],
    ['equal labels preserve stable input order', 'ivy ash ivy elm', '%str(|)', '3|1|4|2'],
    ['one item has rank one', 'single', '%str(,)', '1'],
) {
    my ($title, $list, $sep, $expected) = @$case;
    $record->('idx4list_in_alphabet_ord', $title, <<"SAS", $expected, helpers => ['rank4grps']);
%idx4list_in_alphabet_ord(list=$list,outdsd=work.\@id\@_rank,index_list_var=mcp_ranks,sep=$sep);
%let mcp_observed=&mcp_ranks;
SAS
}

$record->('make_global_vars_with_prefix', 'default value populates exactly three requested globals', <<'SAS', '-9,-9,-9,0');
%make_global_vars_with_prefix(3,varname=ml66_seed);
%let mcp_observed=&ml66_seed1,&ml66_seed2,&ml66_seed3,%symexist(ml66_seed4);
SAS
$record->('make_global_vars_with_prefix', 'zero-count request creates no variables', <<'SAS', '0,0');
%make_global_vars_with_prefix(0,varname=ml67_seed,value4var=oak);
%let mcp_observed=%symexist(ml67_seed0),%symexist(ml67_seed1);
SAS
$record->('make_global_vars_with_prefix', 'custom quoted value survives creation of a global', <<'SAS', 'oak ash|1');
%make_global_vars_with_prefix(1,varname=ml68_seed,value4var=%str(oak ash));
%let mcp_observed=&ml68_seed1|%symglobl(ml68_seed1);
SAS

for my $case (
    ['default separator creates a usable DATA step IN list', 'Oak Ash', '', 'Oak Ash'],
    ['explicit space delimiter splits a phrase into separate tokens', 'Oak elder tree', '%str( )', 'Oak'],
    ['pipe-delimited list preserves a phrase with a space', 'Oak|elder tree', '%str(\|)', 'Oak elder tree'],
) {
    my ($title, $list, $sep, $expected) = @$case;
    $record->('vars4where_in', $title, <<"SAS", $expected);
data work.\@id\@_in;
    length tag \$20;
    tag='Ash'; seq=2; output;
    tag='Oak'; seq=1; output;
    tag='elder tree'; seq=3; output;
    tag='oak'; seq=4; output;
run;
data work.\@id\@_out;
    set work.\@id\@_in;
    if tag in %vars4where_in(vars=$list,sep=$sep);
run;
proc sql noprint;
    select tag into :mcp_observed separated by ' ' from work.\@id\@_out order by seq;
quit;
SAS
}

for my $case (
    ['separate ordinary and coded missing responses', '3 .N .X . .A 0', '2,4,1,1,1'],
    ['repeated coded responses are counted independently', '.N .N .X', '0,3,2,1,0'],
    ['signed values and zero are all valid responses', '-4 0 9', '3,0,0,0,0'],
    ['empty input still produces an aggregate row', '', '0,0,0,0,0'],
) {
    my ($title, $values, $expected) = @$case;
    my $assignments = join ' ', map { "answer=$_; output;" } split / /, $values;
    $record->('countm', $title, <<"SAS", $expected);
data work.\@id\@_in;
    length answer 8;
    $assignments
    stop;
run;
proc sql;
    create table work.\@id\@_out as select %countm(answer) from work.\@id\@_in;
quit;
data _null_;
    set work.\@id\@_out;
    call symputx('mcp_observed',catx(',',of _numeric_),'G');
run;
SAS
}

my $metadata = <<'SAS';
data work.@id@_in;
    length measure_b 8 key $5 Measure_a 4 stamp 8 untreated 8;
    format measure_b comma8.2 key $char5. stamp yymmdd10.;
    measure_b=3.25; key='s1'; Measure_a=5; stamp='01jan2025'd; untreated=9;
run;
SAS

for my $case (
    ['format metadata names the date format', "lowcase(name)='stamp'", 'YYMMDD'],
    ['format metadata distinguishes formatted and unformatted numerics', "lowcase(name) in ('measure_b','measure_a')", '<none>|COMMA'],
    ['format metadata retains the character format', "lowcase(name)='key'", '$CHAR'],
    ['format metadata includes a numeric column with no format', "lowcase(name)='untreated'", '<none>'],
) {
    my ($title, $where, $expected) = @$case;
    $record->('getdsdvarsfmt', $title, $metadata . <<"SAS", $expected);
%getdsdvarsfmt(work.\@id\@_in,work.\@id\@_fmt);
proc sql noprint;
    select coalescec(upcase(format),'<none>') into :mcp_observed separated by '|'
    from work.\@id\@_fmt where $where order by lowcase(name);
quit;
SAS
}

my $column_count = "select count(*) into :mcp_observed trimmed from work.\@id\@_names;\n";
my $column_positions = <<'SAS';
select cats(lowcase(name),':',varnum) into :mcp_observed separated by ' ' from work.@id@_names order by varnum;
SAS
my $column_type = <<'SAS';
select cats(lowcase(name),':',type) into :mcp_name trimmed from work.@id@_names;
select count(*) into :mcp_varnum trimmed from dictionary.columns
    where libname='WORK' and memname=upcase('@id@_names') and upcase(name)='VARNUM';
%let mcp_observed=&mcp_name|&mcp_varnum;
SAS
for my $case (
    ['case-insensitive matching preserves descriptor order', '^measure_', 1, 1, 'measure_b:1 measure_a:3', $column_positions],
    ['complement preserves original descriptor positions', '^measure_', 0, 1, 'key:2 stamp:4 untreated:5', $column_positions],
    ['default layout omits the VARNUM column', '^key$', 1, 0, 'key:2|0', $column_type],
    ['regex that matches no names returns zero observations', '^no_match$', 1, 1, '0', $column_count],
) {
    my ($title, $pattern, $match, $keep, $expected, $assertion) = @$case;
    $record->('VarnamesInDsd', $title, $metadata . <<"SAS", $expected);
%VarnamesInDsd(work.\@id\@_in,$pattern,$match,work.\@id\@_names,keepvarnum=$keep);
proc sql noprint;
    $assertion
quit;
SAS
}

for my $case (
    ['mixed byte lengths are summed separately by variable type', '^(measure_|key)', 'key:5:5 measure_a:4:12 measure_b:8:12', ''],
    ['one numeric field has its exact storage length', '^stamp$', 'stamp:8:8', ''],
    ['custom aggregate field contains the sum for all character matches', '^key$', 'key:5:5', 'bytes_total'],
) {
    my ($title, $pattern, $expected, $custom_total) = @$case;
    my $total = $custom_total || 'var_length_sum';
    my $options = $custom_total ? ",sum_vars_lengthoutvar=$total" : '';
    $record->('vars_length_dsd', $title, $metadata . <<"SAS", $expected, helpers => ['KeepColMatchingRgx']);
%vars_length_dsd(dsd=\@id\@_in,vars_rgx=%str($pattern),dsdout=work.\@id\@_lengths,sum_vars_length=1$options);
proc sql noprint;
    select cats(lowcase(name),':',length,':',$total) into :mcp_observed separated by ' '
    from work.\@id\@_lengths order by lowcase(name);
quit;
SAS
}

my $rename_input = <<'SAS';
data work.@id@_in;
    length key $4;
    key='row1'; temp1=11; temp2=22; temp3=33; flag=1;
run;
SAS
my $descriptor = <<'SAS';
proc sql noprint;
    select lowcase(name) into :mcp_observed separated by ' ' from dictionary.columns
    where libname='WORK' and memname=upcase('@id@_out') order by varnum;
quit;
SAS

for my $case (
    ['append a suffix only to the selected numeric variable', 'temp2', '_new', 'key temp1 temp2_new temp3 flag'],
    ['append a suffix to character and numeric names', 'key temp3', '_v', 'key_v temp1 temp2 temp3_v flag'],
    ['append a numeric suffix to two adjacent field names', 'temp1 temp2', '0', 'key temp10 temp20 temp3 flag'],
) {
    my ($title, $targets, $suffix, $expected) = @$case;
    $record->('Rename_Add_Suffix', $title, $rename_input . <<"SAS" . $descriptor, $expected);
data work.\@id\@_out; set work.\@id\@_in; %Rename_Add_Suffix($targets,$suffix); run;
SAS
}

for my $case (
    ['prefix replacement stops after one numeric suffix', 'measure', 1, 'key measure1 temp2 temp3 flag'],
    ['prefix replacement covers all requested numeric suffixes', 'value_', 3, 'key value_1 value_2 value_3 flag'],
    ['zero count preserves the descriptor', 'unused', 0, 'key temp1 temp2 temp3 flag'],
) {
    my ($title, $prefix, $count, $expected) = @$case;
    $record->('Rename_OldPrefix2NewPrefix', $title, $rename_input . <<"SAS" . $descriptor, $expected);
data work.\@id\@_out; set work.\@id\@_in; %Rename_OldPrefix2NewPrefix(temp,$prefix,$count); run;
SAS
}

for my $case (
    ['prefix every field when the exclusion list is empty', '', 'p_key p_temp1 p_temp2 p_temp3 p_flag'],
    ['exclude one field using an uppercase name', 'KEY', 'key p_temp1 p_temp2 p_temp3 p_flag'],
    ['case-insensitive matching applies to every exclusion', 'key tEmp2 flag', 'key p_temp1 temp2 p_temp3 flag'],
) {
    my ($title, $exclude, $expected) = @$case;
    $record->('prefixvars', $title, $rename_input . <<"SAS" . $descriptor, $expected);
%prefixvars(work.\@id\@_in,p_,work.\@id\@_out,excludevars=$exclude);
SAS
}

for my $case (
    ['requested output contains the singleton numeric key', '3 7 3', '7|1|1', 0],
    ['all repeated keys produce an empty named output', '2 2 8 8', '<empty>|0|1', 0],
    ['singleton filter leaves the unrelated WORK.B dataset intact', '4 4 5 9', '5 9|1|1|42', 1],
) {
    my ($title, $values, $expected, $check_work_b) = @$case;
    my $setup = $check_work_b ? 'data work.b; sentinel=42; run;' : '';
    my $check = $setup ? <<'SAS' : '';
%let mcp_sentinel=;
proc sql noprint; select sentinel into :mcp_sentinel trimmed from work.b; quit;
%let mcp_observed=&mcp_observed|&mcp_sentinel;
SAS
    my $assignments = join ' ', map { "key=$_; output;" } split / /, $values;
    $record->('rm_all_dups4var', $title, <<"SAS", $expected, helpers => ['totobsindsd']);
data work.\@id\@_in; $assignments run;
$setup
%rm_all_dups4var(dsdin=work.\@id\@_in,var=key,nodupdsdout=work.\@id\@_out,nodup_indicator=mcp_unique_flag);
quit;
%let mcp_keys=<empty>;
proc sql noprint;
    select key into :mcp_keys separated by ' ' from work.\@id\@_out order by key;
quit;
%let mcp_observed=&mcp_keys|&mcp_unique_flag|%sysfunc(exist(work.\@id\@_out));
$check
SAS
}

for my $case (
    ['grouped scaling uses each group minimum and maximum', 'grp', 8, 1, '1:0 2:2 3:8 4:0 5:8'],
    ['ungrouped range scaling reads the original input and keeps fractions', '', 1, 0, '1:0 2:0.25 3:1 4:0 5:0.5'],
) {
    my ($title, $ids, $factor, $round, $expected) = @$case;
    $record->('scale4range', $title, <<"SAS", $expected);
data work.\@id\@_in;
    grp='B'; seq=5; score=6; output;
    grp='A'; seq=1; score=2; output;
    grp='A'; seq=3; score=10; output;
    grp='A'; seq=2; score=4; output;
    grp='B'; seq=4; score=2; output;
run;
%scale4range(dsdin=work.\@id\@_in,ids=$ids,vars=score,factor4mult=$factor,round_or_not=$round,outdsd=work.\@id\@_out);
proc sql noprint;
    select cats(seq,':',round(score,.00000001)) into :mcp_observed separated by ' ' from work.\@id\@_out order by seq;
quit;
SAS
}

die 'Expected exactly fifty new library cases' unless @$cases == 50;
return $cases;
