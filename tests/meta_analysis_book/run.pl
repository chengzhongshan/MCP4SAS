#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use Digest::SHA qw(sha256_hex);
use File::Spec;
use FindBin qw($Bin);
use lib "$Bin/..";
use Getopt::Long qw(GetOptions);
use JSON::PP;
use SAS_Book_Graphics qw(read_figures has_figure_text);
use Time::HiRes qw(time);

my ($book, $out, $profile, $config, $prepare_only, $timeout) = ('', '', '', '', 0, undef);
GetOptions('book=s' => \$book, 'out=s' => \$out, 'profile=s' => \$profile,
    'config=s' => \$config, 'prepare-only' => \$prepare_only,
    'timeout=i' => \$timeout) or die "Invalid options\n";
die "Usage: $0 --book FILE --out NEW_DIR [--prepare-only | --profile NAME [--config FILE]]\n"
    unless $book && $out && ($prepare_only || $profile);
$timeout //= lc($profile) eq 'winlocal' ? 600 : 300;

sub read_file {
    my ($path) = @_;
    open my $file, '<:raw', $path or die "Cannot read $path: $!\n";
    local $/;
    return <$file> // '';
}

sub save {
    my ($path, $content) = @_;
    open my $file, '>:raw', $path or die "Cannot write $path: $!\n";
    print {$file} $content;
    close $file or die "Cannot finish $path: $!\n";
}

my $original = read_file($book);
my $source = $original;
$source =~ s/\r\n?/\n/g;
my @sections;
my %seen;
my $line_number = 0;
for my $line (split /\n/, $source) {
    ++$line_number;
    if ($line =~ /^\s*((\d+)\.\d+)\s+\(pgs?\b.*\S/i) {
        my ($id, $number) = ($1, $2);
        my $occurrence = ++$seen{$id};
        $id .= chr(96 + $occurrence) if $occurrence > 1;
        push @sections, {id => $id, chapter => $number, line => $line_number, title => $line, source => ''};
    } elsif (@sections) {
        $sections[-1]{source} .= "$line\n";
    }
}
die "Expected both the opening data table and the final listing from publication 55810\n"
    unless $source =~ /Publication code:\s+55810\b/ && @sections
        && $sections[0]{id} eq '2.1' && $sections[-1]{id} eq '11.10';
my %sections = map { $_->{id} => $_ } @sections;
my @bone = grep { /\S/ } split /\n/, $sections{'2.1'}{source};
die "Expected 20 rows in Table 2.1\n" unless @bone == 20
    && !grep { !/^\s*\d+\s+\d+\s+[FM]\s+\d+\s+-?\d*\.\d+\s*$/ } @bone;
my $bone_rows = join "\n", @bone;

my $fixtures = read_file("$Bin/fixtures.sas");
$fixtures =~ s/\r\n?/\n/g;
$fixtures =~ s/^BOOK_BONE_ROWS$/$bone_rows/m or die "Bone fixture placeholder is missing\n";
my %chapter_fixtures;
while ($fixtures =~ /^\/\* BOOK_CHAPTER (\d+) \*\/\n(.*?)(?=^\/\* BOOK_CHAPTER |\z)/msg) {
    $chapter_fixtures{$1} = $2;
}
my $program = <<'SAS';
options notes noerrorabend nosyntaxcheck;
%let bookroot=%sysfunc(pathname(work));
data _null_;
    length created $1024;
    do chapter=2 to 11;
        created=dcreate(cats('book', chapter), symget('bookroot'));
        if missing(created) then put 'ERROR: Could not create chapter directory ' chapter;
    end;
run;
SAS
for my $number (2..11) {
    $program .= qq(libname ch$number "&bookroot/book$number";\n);
}
$program .= qq(libname aa "&bookroot/book6";\n);
$program .= $chapter_fixtures{0} // '';

my %plot_inputs = (
    '2.7' => 'The 20 studies from Table 2.1',
    '2.8' => 'The 20 studies from Table 2.1',
    '2.12' => 'Table 2.1 with the regrouping in the listing',
    '3.4' => 'Synthetic Cohen 1983 fixture supplied to the interactive macro',
    '3.5' => 'Book simulation with deterministic seeds',
    '3.6' => 'The 54 Devine and Cook studies supplied for Figure 3.5',
    '3.8' => 'Synthetic Cohen 1983 fixture',
    '3.10' => 'BAC90 data supplied in listing 3.9',
    '3.11' => 'BAC90 data supplied in listing 3.9',
    '11.6' => 'Table 11.6',
    '11.9' => 'Table 11.6',
);
my %plot_labels = (
    '2.7' => ['Normal Quantile', 'Standardize Effect Size'],
    '2.8' => ['Normal Quantile', 'Standardize Effect Size'],
    '2.12' => ['Male', 'Female'],
    '3.4' => ['Effect', 'Upper CI'],
    '3.5' => ['Total Sample Size', 'Effect Size Estimate'],
    '3.6' => ['Total Sample Size', 'Effect-Size Estimate', 'Unpublished Published'],
    '3.10' => ['Alcohol vs Control', 'Alcohol vs Placebo', 'Antiplacebo vs Control', 'Placebo vs Control'],
    '3.11' => ['All Types', 'Alcohol vs Control', 'Alcohol vs Placebo', 'Antiplacebo vs Control', 'Placebo vs Control'],
    '11.9' => ['Laboratory Study', 'Field Study'],
);
my %printer_plots = (
    '2.11' => 'The 20 studies from Table 2.1',
    '3.1' => 'Synthetic Cohen 1983 fixture',
    '11.2' => 'Table 11.6',
);

sub terminate_cards {
    my ($code) = @_;
    my $terminator = '';
    my @lines;
    for my $line (split /\n/, $code) {
        if ($terminator && $line =~ /^\s*(?:(?:run|quit)\s*;|(?:proc|data)\s+\w|%\w+)/i) {
            push @lines, $terminator;
            $terminator = '';
        }
        if ($terminator && index($line, $terminator) >= 0) {
            $terminator = '';
        } elsif (!$terminator && $line =~ /^\s*(?:cards|datalines|lines)(4?)\s*;\s*$/i) {
            $terminator = $1 ? ';;;;' : ';';
        }
        push @lines, $line;
    }
    push @lines, $terminator if $terminator;
    return join("\n", @lines) . "\n";
}

sub portable_source {
    my ($id, $code) = @_;
    $code = terminate_cards($code);
    $code =~ s{^([ \t]*libname\s+\w+\s+)(['"])[a-z]:\\(?:research\\)?metabook\\ch(\d+)\\dataset\2\s*;}{$1"&bookroot/book$3";}gmi;
    $code =~ s{^([ \t]*libname\s+gdevice0\s+)["'][a-z]:\\tmp["']\s*;}{$1"&bookroot";}gmi;
    $code =~ s{\binfile\s+["'][a-z]:\\[^"'\r\n]*\\bone\.dat["']}{infile bookbone}gi;
    # Send the high-resolution plots to the HTML destination.
    $code =~ s{^\s*filename\s+\S+\s+["'][a-z]:\\tmp\\\w+\.cgm["'];}{}gmi;
    $code =~ s{filename &ghout "&gdir\\&ghout\.\.cgm";}{}gi;
    $code =~ s{\bdevice=cgmmwwc\b}{device=svg}gi;
    $code =~ s{\bgsfname=\S+|\bgsfmode=replace}{}gi;
    $code =~ s{\s+ftext=hwcgm005\b}{}gi;
    $code =~ s{\bNAME = '&CC'}{NAME = "&CC"}gi if $id eq '3.7';
    if ($id =~ /^(?:2\.12|3\.10|3\.11|11\.9)$/) {
        $code = "ods graphics off;\n$code\nods graphics on;\n";
    }
    my $seed = 47291;
    $code =~ s{\bseed\s*=\s*int\(time\(\)\)}{'seed=' . $seed++}gei;
    $code =~ s{\bdata=ch3\.data302\b}{data=data302}gi if $id eq '3.5';
    $code =~ s/%wavgmeta\(/%book_wavgmeta(/gi;
    $code =~ s/%book_wavgmeta\(([^;]+)\);/%book_wavgmeta($1,already_z=1);/i if $id eq '2.6';
    if ($id eq '3.4') {
        # SASPy has no Display Manager terminal. Supply the prompt values as macro arguments.
        $code =~ s/^%funnelin;\s*\n//mi;
        $code .= '%funnel(ch3.cohen83,effect,"Effect",-.5,1,.25,upper,"Upper CI",-.5,1.5,.25,&bookroot,fig304);' . "\n";
    }
    if ($id eq '3.6') {
        # The companion gives the data. The printed Figure 3.5 supplies the scales and legend.
        $code .= <<'SAS';
run;
data _null_;
    set ch3.fig305 end=last_study;
    unpublished + (type='D');
    published + (type='J');
    if last_study and (_n_ ne 54 or unpublished ne 21 or published ne 33) then
        put 'ERROR: Figure 3.5 study counts differ from the companion data.';
run;
proc format;
    value $publication 'D'='Unpublished' 'J'='Published';
run;
title;
goptions reset=all device=svg;
axis1 order=(0 to 160 by 20) label=(a=90 'Total Sample Size');
axis2 order=(-.4 to 1.4 by .3) label=('Effect-Size Estimate');
legend1 label=none frame across=2 order=('Unpublished' 'Published');
symbol1 v=circle i=none c=black;
symbol2 v=dot i=none c=black;
proc gplot data=ch3.fig305;
    plot size*effect=type / haxis=axis2 vaxis=axis1 hminor=0 vminor=0 frame legend=legend1;
    format type $publication.;
run;
quit;
SAS
    }
    $code =~ s/%let vlist([12]) /%let varlist$1 /gi if $id eq '9.3';
    if ($id =~ /^9\.(?:2|7|10)$/) {
        $code =~ s/\bestimate\s*=\s*est;\s*\n//i;
        if ($id ne '9.7') {
            my $data = $id eq '9.2' ? 'ex92out' : 'ex99out';
            $code .= "data ch9.${data}2; set ch9.$data; run;\n";
        }
    }
    return $code;
}

my @order = ($sections{'3.7'}, grep { $_->{id} ne '3.7' } @sections);
my %inserted;
my @cases;
my $previous_has_plot = 0;
for my $section (@order) {
    my ($id, $number) = @{$section}{qw(id chapter)};
    my $kind = $id eq '2.1' ? 'data_table' : 'listing';
    $kind = 'interactive_macro_definition' if $id eq '3.3';
    my $code = $kind eq 'data_table'
        ? "proc sql noprint; select count(*) into :book_bone_count trimmed from ch2.ex27; quit;\n"
            . '%if &book_bone_count ne 20 %then %do; %put ERROR: Table 2.1 row count mismatch; %end;'
        : portable_source($id, $section->{source});
    if ($kind eq 'interactive_macro_definition') {
        $code .= '%if not %sysmacexist(funnelin) %then %do; %put ERROR: FUNNELIN did not compile; %end;' . "\n";
    }
    if ($id ne '3.7' && $chapter_fixtures{$number} && !$inserted{$number}++) {
        $program .= $chapter_fixtures{$number};
    }
    my $has_plot = exists $plot_inputs{$id} || exists $printer_plots{$id};
    my $marker = $has_plot ? $id : $previous_has_plot ? 'other' : '';
    $previous_has_plot = $has_plot;
    $program .= "\n%put MCP4SAS_BOOK_BEGIN=$id;\n%let syscc=0;\n"
        . ($marker ? qq(ods text="MCP4SAS_META_CASE=$marker";\n) : '')
        . "$code\nrun;\nquit;\n"
        . "%put MCP4SAS_BOOK_END=$id;\n";
    push @cases, { map { $_ => $section->{$_} } qw(id chapter line title) };
    $cases[-1]{kind} = $kind;
    $cases[-1]{source_sha256} = sha256_hex($section->{source});
    $cases[-1]{plot_input} = $plot_inputs{$id} // $printer_plots{$id} if $has_plot;
}
$program .= "\n%put MCP4SAS_BOOK_COMPLETE;\n";

mkdir $out or die "Output directory must be new: $out: $!\n";
$out = abs_path($out);
my $json = JSON::PP->new->canonical->pretty;
my $manifest = {
    input_sha256 => sha256_hex($original),
    program_sha256 => sha256_hex($program),
    profile => $profile, cases => \@cases,
};
save("$out/book.sas", $program);
save("$out/manifest.json", $json->encode($manifest));
$| = 1;
print "Prepared ", scalar(@cases), " listings and data sections in $out\n";
exit if $prepare_only;

my $repo = abs_path("$Bin/../..");
$config = abs_path($config) // die "Cannot find SASPy config\n" if $config;
chdir $out or die "Cannot enter $out: $!\n";
local $ENV{OPEN_RESULT} = '0';
local $ENV{SAS_ODA_AUTOLOAD_MACROS} = '0';
local $ENV{SAS_ODA_MACRO_LOADING} = 'none';
delete $ENV{SAS_LOCAL_HOME_DIR};
my @command = ($^X, "$repo/run_sas_codes_or_files_in_ODA.pl",
    '--file', "$out/book.sas", '--saspy-cfgname', $profile,
    '--run-timeout-seconds', $timeout, '--output-prefix', "$out/book_result");
push @command, '--saspy-cfgfile', $config if $config;
my $started = time;
my $pid = fork();
die "Cannot start MCP4SAS: $!\n" unless defined $pid;
if (!$pid) {
    open STDOUT, '>', 'runner.log' or die $!;
    open STDERR, '>&', \*STDOUT or die $!;
    exec @command;
    die "Cannot execute MCP4SAS: $!\n";
}
waitpid($pid, 0);
my $runner_status = $?;
my $terminal = -f 'book_result/output.run.status.json'
    ? eval { decode_json(read_file('book_result/output.run.status.json')) } : undef;
my $report = -f 'book_result/output.html.info.txt'
    ? read_file('book_result/output.html.info.txt') : '';
my ($runtime) = $report =~ /^=== SAS Log ===\r?\n(.*?)(?:^=== Output ===|\z)/ms;
$runtime //= '';
my @html_files = glob('book_result/sas_res_*.html');
my $html = join '', map { read_file($_) } @html_files;
my $figures = read_figures($html, 'MCP4SAS_META_CASE');
my %printed;
while ($html =~ /MCP4SAS_META_CASE=([\w.]+)(.*?)(?=MCP4SAS_META_CASE=|\z)/gs) {
    my ($id, $section) = ($1, $2);
    $printed{$id} = 1 if $section =~ m{<pre\b[^>]*>\s*\S.*?</pre>}s;
}
my @messages;
my $active = '';
my %completed;
my %diagnostics;
my %warnings;
for my $line (split /\r?\n/, $runtime) {
    if ($line =~ /^MCP4SAS_BOOK_BEGIN=(\S+)\s*$/) {
        $active = $1;
    } elsif ($line =~ /^MCP4SAS_BOOK_END=(\S+)\s*$/) {
        ++$completed{$1} if $active eq $1;
        $active = '';
    } elsif ($line =~ /^(?:ERROR\b|WARNING: Apparent (?:invocation|symbolic reference)|NOTE: (?:Invalid data|Variable .+ is uninitialized))/i) {
        if (length $active) { push @{$diagnostics{$active}}, $line; }
        else { push @messages, $line; }
    } elsif (length($active) && $line =~ /^WARNING:/i) {
        push @{$warnings{$active}}, $line;
    }
}
for my $case (@cases) {
    my $id = $case->{id};
    $case->{diagnostics} = $diagnostics{$id} // [];
    $case->{warnings} = $warnings{$id} // [];
    if ($plot_inputs{$id}) {
        my $charts = $figures->{$id} // [];
        $case->{figure_count} = scalar @$charts;
        push @{$case->{diagnostics}}, 'SAS HTML has no embedded figure for this case' unless @$charts;
        for my $label (@{$plot_labels{$id} // []}) {
            push @{$case->{diagnostics}}, "Figure text is missing: $label"
                unless has_figure_text($charts, $label);
        }
        if ($id eq '3.6') {
            my @ticks = grep { /^-?\d+(?:\.\d+)?$/ } map { @{$_->{labels}} } @$charts;
            $case->{funnel_axis_ticks} = \@ticks;
            push @{$case->{diagnostics}}, 'Funnel axis ticks differ from Figure 3.5'
                unless join(' ', @ticks) eq '0 20 40 60 80 100 120 140 160 -0.4 -0.1 0.2 0.5 0.8 1.1 1.4';
        }
    }
    if ($printer_plots{$id}) {
        $case->{printer_plot} = $printed{$id} ? JSON::PP::true : JSON::PP::false;
        push @{$case->{diagnostics}}, 'SAS HTML has no printer plot for this case' unless $printed{$id};
    }
    $case->{status} = ($completed{$id} // 0) != 1 ? 'unverified'
        : @{$case->{diagnostics}} ? 'failed' : 'passed';
}
$manifest->{outside_case_diagnostics} = \@messages;
$manifest->{html_files} = \@html_files;
$manifest->{runner_status} = $runner_status;
$manifest->{runner_complete} = $terminal && $terminal->{complete} ? JSON::PP::true : JSON::PP::false;
$manifest->{runner_success} = $terminal && $terminal->{success} ? JSON::PP::true : JSON::PP::false;
$manifest->{complete} = $runtime =~ /^MCP4SAS_BOOK_COMPLETE\s*$/m ? JSON::PP::true : JSON::PP::false;
$manifest->{seconds} = 0 + sprintf('%.2f', time - $started);
save('results.json', $json->encode($manifest));
my $passed = grep { $_->{status} eq 'passed' } @cases;
print "$profile: $passed/", scalar(@cases), " passed. Results: $out/results.json\n";
exit(($passed == @cases && $manifest->{complete} && $manifest->{runner_success} && !@messages && !$runner_status) ? 0 : 1);
