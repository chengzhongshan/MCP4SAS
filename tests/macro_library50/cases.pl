use strict;
use warnings;

use File::Basename qw(dirname);
use lib dirname(__FILE__);
use SAS_Macro_Cases;

my ($cases, $record_case) = SAS_Macro_Cases::catalog(1);

for my $case (
    ['blank value uses fallback', '', 'fallback', 'fallback'],
    ['text is preserved', 'oak', 'fallback', 'oak'],
    ['zero differs from blank', '0', 'fallback', '0'],
) {
    my ($title, $input, $replacement, $expected) = @$case;
    $record_case->('assign_str4missing', $title,
        "%let mcp_observed=%assign_str4missing($input,$replacement);", $expected);
}

for my $case (
    ['last occurrence controls order', 'red blue red green blue', 'red green blue'],
    ['comparison preserves case distinctions', 'Aa aa Aa BB', 'aa Aa BB'],
    ['repeated spaces do not create entries', '  pine   birch  pine   ash', 'birch pine ash'],
) {
    my ($title, $input, $expected) = @$case;
    $record_case->('keep_uniq_lst', $title, "%keep_uniq_lst(mcp_observed,$input);", $expected);
}

for my $case (
    ['pull list in index order', 'red blue green amber', '4 1 3', 'amber red green'],
    ['repeated indexes retain repeated items', 'red blue green', '2 2 1', 'blue blue red'],
    ['extract only the final item', 'p q r s', '4', 's'],
) {
    my ($title, $input, $indexes, $expected) = @$case;
    $record_case->('pull_list', $title, "%let mcp_observed=%pull_list($input,$indexes);", $expected,
        helpers => ['numargs']);
}

for my $case (
    ['list intersection follows query order', 'red green blue', 'blue red', 'red blue'],
    ['intersection retains repeated query hits', 'red blue red other', 'red', 'red red'],
    ['nonmatching case and absent items are omitted', 'AA aa xx', 'aa', 'aa'],
) {
    my ($title, $input, $base, $expected) = @$case;
    $record_case->('list_in_list', $title,
        "%let mcp_observed=%list_in_list(query_list=$input,base_list=$base);", $expected,
        helpers => ['ntokens', '_in_']);
}

for my $case (['quote three whitespace-separated members', 'oak    ash birch', '"oak" "ash" "birch"'],
              ['quote one member without changing its text', 'oak', '"oak"']) {
    my ($title, $list, $expected) = @$case;
    $record_case->('dbquote_vars', $title, "%let mcp_list=$list;\n" . <<'SAS', $expected);
%let mcp_observed=%dbquote_vars(&mcp_list);
SAS
}

my $column_input = <<'SAS';
data work.@id@_in;
    length name $12;
    label name='Sample name';
    format name $12.;
    name='test'; age=12; score=4;
run;
SAS
$record_case->('getnumorcharvars4dsd', 'select exactly the numeric column names', $column_input . <<'SAS', 'age score');
%getnumorcharvars4dsd(work.@id@_in,work.@id@_out,1);
proc sql noprint; select lowcase(name) into :mcp_observed separated by ' ' from work.@id@_out order by name; quit;
SAS
$record_case->('getnumorcharvars4dsd', 'retain the character label and format', $column_input . <<'SAS', '1');
%getnumorcharvars4dsd(work.@id@_in,work.@id@_out,0);
proc sql noprint;
    select count(*) into :mcp_observed trimmed from work.@id@_out
    where lowcase(name)='name' and label='Sample name' and format='$12.' and type='char';
quit;
SAS
$record_case->('getnumorcharvars4dsd', 'return an empty table for an absent type', <<'SAS', '0');
data work.@id@_in; x=1; run;
%getnumorcharvars4dsd(work.@id@_in,work.@id@_out,0);
proc sql noprint; select count(*) into :mcp_observed trimmed from work.@id@_out; quit;
SAS

for my $case (
    ['zero rows still have a descriptor', 'length id 8 name $12; stop;', '0,2'],
    ['single row has three variables', 'a=1; b=2; c=3;', '1,3'],
    ['multiple output rows counted once each', 'do x=2 to 6 by 2; output; end;', '3,1'],
) {
    my ($title, $body, $expected) = @$case;
    $record_case->('obsnvars', $title,
        "data work.\@id\@_in; $body run;\n%obsnvars(ds=work.\@id\@_in);\n%let mcp_observed=&nobs,&nvars;", $expected);
}

for my $case (
    ['ordinary and special numeric missing values', 'x=.; output; x=.A; output;', '1'],
    ['numeric zero is present', 'x=.; output; x=0; output;', '0'],
    ['blank character cells are missing', "length x \$5; x=' '; output; x='   '; output;", '1'],
) {
    my ($title, $body, $expected) = @$case;
    $record_case->('iscolallempty', $title,
        "data work.\@id\@_in; $body run;\n%iscolallempty(work.\@id\@_in,x,mcp_observed);", $expected);
}

for my $case (
    ['numeric duplicate produces one extra row', 'x=3; output; x=1; output; x=3; output;', '1,1,2'],
    ['unique keys set a false indicator', 'x=3; output; x=1; output; x=2; output;', '0,0,3'],
    ['character duplicates and case distinction', "length x \$4; x='a'; output; x='A'; output; x='a'; output;", '1,1,2'],
) {
    my ($title, $body, $expected) = @$case;
    $record_case->('have_dups4var', $title, "data work.\@id\@_in; $body run;\n" . <<'SAS', $expected, helpers => ['totobsindsd']);
%have_dups4var(dsdin=work.@id@_in,var=x,dup_indicator=mcp_dup,dupdsdout=work.@id@_dup,nodupdsdout=work.@id@_unique);
proc sql noprint;
    select count(*) into :mcp_n_dup trimmed from work.@id@_dup;
    select count(*) into :mcp_n_unique trimmed from work.@id@_unique;
quit;
%let mcp_observed=&mcp_dup,&mcp_n_dup,&mcp_n_unique;
SAS
}

my $group_input = <<'SAS';
data work.@id@_in;
    grpkey=2; score=8; output;
    grpkey=1; score=5; output;
    grpkey=2; score=1; output;
    grpkey=1; score=3; output;
    grpkey=3; score=6; output;
run;
SAS
for my $case (
    ['ascending ranks within each group', 0, '1:3:1 1:5:2 2:1:1 2:8:2 3:6:1'],
    ['descending ranks within each group', 1, '1:5:1 1:3:2 2:8:1 2:1:2 3:6:1'],
) {
    my ($title, $desc, $expected) = @$case;
    $record_case->('dup_rows_by_grp', $title, $group_input .
        "%dup_rows_by_grp(work.\@id\@_in,grpkey,score,$desc,work.\@id\@_out);\n" . <<'SAS', $expected);
data work.@id@_check; set work.@id@_out; seq=_n_; run;
proc sql noprint;
    select cats(grpkey,':',score,':',ord) into :mcp_observed separated by ' ' from work.@id@_check order by seq;
quit;
SAS
}
$record_case->('dup_rows_by_grp', 'group indexes advance through singleton groups', <<'SAS', '1:1 2:1 3:1');
data work.@id@_in; do grpkey=5 to 1 by -2; score=grpkey; output; end; run;
%dup_rows_by_grp(work.@id@_in,grpkey,score,0,work.@id@_out);
proc sql noprint; select cats(grp,':',ord) into :mcp_observed separated by ' ' from work.@id@_out order by grp; quit;
SAS

for my $case (
    ['select the lowest sort value per key', 1, '', '1:3 2:1 3:6'],
    ['select the highest sort value per key', 0, '', '1:5 2:8 3:6'],
    ['apply a cutoff to selected minima', 1, '>=3', '1:3 3:6'],
) {
    my ($title, $first, $cutoff, $expected) = @$case;
    $record_case->('Remove_dups_in_dsd', $title, $group_input .
        "%Remove_dups_in_dsd(work.\@id\@_in,score,grpkey,$first,work.\@id\@_out,$cutoff);\n" . <<'SAS', $expected);
proc sql noprint;
    select cats(grpkey,':',score) into :mcp_observed separated by ' ' from work.@id@_out order by grpkey;
quit;
SAS
}

for my $case (
    ['rename a single column from a macro variable', ['alpha'], 'colalpha col2 col3 key'],
    ['rename all three columns using indirect resolution', [qw(beta delta gamma)], 'colbeta coldelta colgamma key'],
    ['rename two columns while preserving descriptor order', [qw(zeta epsilon)], 'colzeta colepsilon col3 key'],
) {
    my ($title, $names, $expected) = @$case;
    my $vars = join "\n", map { '%let mcp_name' . ($_+1) . '=' . $names->[$_] . ';' } 0 .. $#$names;
    $record_case->('rename_cols_with_macro_vars', $title, "data work.\@id\@_in; col1=11; col2=22; col3=33; key=1; run;\n$vars\n" .
        '%rename_cols_with_macro_vars(' . @$names . ',work.@id@_in,col,mcp_name);' . "\n" . <<'SAS', $expected);
proc sql noprint;
    select lowcase(name) into :mcp_observed separated by ' ' from dictionary.columns
    where libname='WORK' and memname=upcase('@id@_in') order by varnum;
quit;
SAS
}

for my $case (
    ['rename one variable inside a DATA step', 'a', 'first', 'first b c'],
    ['rename three variables in input order', 'a b c', 'red blue green', 'red blue green'],
    ['stop at the shorter replacement list', 'a b c', 'first second', 'first second c'],
) {
    my ($title, $old, $new, $expected) = @$case;
    $record_case->('Rename_Oldvarlist2Newvarlist', $title,
        "data work.\@id\@_out; a=1; b=2; c=3; %Rename_Oldvarlist2Newvarlist($old,$new); run;\n" . <<'SAS', $expected);
proc sql noprint;
    select lowcase(name) into :mcp_observed separated by ' ' from dictionary.columns
    where libname='WORK' and memname=upcase('@id@_out') order by varnum;
quit;
SAS
}

my $matrix_input = <<'SAS';
data work.@id@_in;
    length rowkey $4 colkey $1;
    rowkey='r2'; colkey='B'; val=5; output;
    rowkey='r1'; colkey='A'; val=0; output;
    rowkey='r2'; colkey='A'; val=-2; output;
run;
SAS
$record_case->('dsd2matrix', 'transpose unsorted records by row and column', $matrix_input . <<'SAS', 'r1:0:. r2:-2:5');
%dsd2matrix(work.@id@_in,rowkey,colkey,val,work.@id@_out);
proc sql noprint; select cats(rowkey,':',A,':',B) into :mcp_observed separated by ' ' from work.@id@_out order by rowkey; quit;
SAS
$record_case->('dsd2matrix', 'keep an explicit special missing value distinct from zero', <<'SAS', '1');
data work.@id@_in;
    rowkey='r1'; colkey='A'; val=.A; output;
    rowkey='r1'; colkey='B'; val=0; output;
run;
%dsd2matrix(work.@id@_in,rowkey,colkey,val,work.@id@_out);
proc sql noprint; select count(*) into :mcp_observed trimmed from work.@id@_out where rowkey='r1' and A=.A and B=0; quit;
SAS
$record_case->('dsd2matrix', 'one column and one row retain the observed value', <<'SAS', 'r0:42');
data work.@id@_in; rowkey='r0'; colkey='A'; val=42; run;
%dsd2matrix(work.@id@_in,rowkey,colkey,val,work.@id@_out);
data _null_; set work.@id@_out; call symputx('mcp_observed',cats(rowkey,':',A),'G'); run;
SAS

$record_case->('longdsd2matlabmatrix', 'preserve special missing values while replacing ordinary missing values', <<'SAS', '1');
data work.@id@_in;
    rowkey='r1'; colkey='A'; val=.A; output;
    rowkey='r1'; colkey='B'; val=.; output;
    rowkey='r1'; colkey='C'; val=0; output;
run;
%longdsd2matlabmatrix(work.@id@_in,rowkey,colkey,val,-9,work.@id@_out,);
proc sql noprint;
    select count(*) into :mcp_observed trimmed from work.@id@_out where rowkey='r1' and A=.A and B=-9 and C=0;
quit;
SAS
$record_case->('longdsd2matlabmatrix', 'transpose numeric column IDs and retain a numeric row identifier', <<'SAS', '7:15:-3 8:-9:20');
data work.@id@_in;
    rowkey=8; colkey=20; val=20; output;
    rowkey=7; colkey=20; val=-3; output;
    rowkey=7; colkey=10; val=15; output;
run;
%longdsd2matlabmatrix(work.@id@_in,rowkey,colkey,val,-9,work.@id@_out,);
proc sql noprint;
    select cats(rowkey,':',_10,':',_20) into :mcp_observed separated by ' ' from work.@id@_out order by rowkey;
quit;
SAS
$record_case->('longdsd2matlabmatrix', 'export matrix and labels beneath explicitly selected SAS HOME', $matrix_input . <<'SAS', 'r1:0:-9 r2:-2:5', local_home => 1);
%macro mcp_library_export;
    %if not %sysfunc(fileexist(%superq(PIPELINE_SAS_HOME)/mcp-library-owner.txt)) %then %do;
        %let mcp_observed=staging marker missing;
        %return;
    %end;
    %longdsd2matlabmatrix(work.@id@_in,rowkey,colkey,val,-9,work.@id@_out,%superq(PIPELINE_SAS_HOME));
    proc sql noprint;
        select cats(rowkey,':',A,':',B) into :mcp_observed separated by ' ' from work.@id@_out order by rowkey;
    quit;
%mend;
%mcp_library_export;
SAS

my $missing_input = <<'SAS';
data work.@id@_in;
    length a b $1;
    id=1; x=1; y=2; a='x'; b='y'; output;
    id=2; x=1; y=.; a='x'; b=' '; output;
    id=3; x=.; y=.; a=' '; b=' '; output;
run;
SAS
for my $case (
    ['retain rows having at most one numeric missing value', 1, 0, '_numeric_', '1 2'],
    ['reverse mode retains at least three observed numeric columns', 3, 1, '_numeric_', '1'],
    ['evaluate missingness only across character columns', 0, 0, '_character_', '1'],
) {
    my ($title, $cutoff, $reverse, $type, $expected) = @$case;
    $record_case->('rm_rows_gt_nmissing', $title, $missing_input .
        "%rm_rows_gt_nmissing(dsd=work.\@id\@_in,nmissing_cutoff=$cutoff,reverse=$reverse,tgt_var_type=$type,dsdout=work.\@id\@_out,missing_summ_dsd=work.\@id\@_miss);\n" . <<'SAS', $expected, helpers => ['TotVarsInDsd']);
proc sql noprint; select id into :mcp_observed separated by ' ' from work.@id@_out order by id; quit;
SAS
}

for my $case (
    ['trim leading spaces for character lengths', "name='   oak'; city='San Jose'; output;", '1', '3,8'],
    ['preserve leading spaces when requested', "name='   oak'; city=' New York'; output;", '0', '6,9'],
    ['retain independent maxima across multiple rows', "name='oak'; city='LA'; output; name='birch'; city='Rome'; output;", '1', '5,4'],
) {
    my ($title, $rows, $trim, $expected) = @$case;
    $record_case->('get_vars_max_length', $title, "data work.\@id\@_in; length name city \$20; $rows run;\n" .
        "%get_vars_max_length(dsdin=work.\@id\@_in,vars=name city,macrotag4varslen=mcplen,rm_leading_spaces=$trim,dsdout=work.\@id\@_out);\n%let mcp_observed=&mcplen1,&mcplen2;", $expected,
        helpers => ['ntokens']);
}

die 'Expected exactly fifty distinct library cases' unless @$cases == 50;
return $cases;
