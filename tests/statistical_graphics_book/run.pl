#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use Digest::SHA qw(sha256_hex);
use File::Spec;
use FindBin qw($Bin);
use Getopt::Long qw(GetOptions);
use IO::Socket::INET;
use JSON::PP;
use Mojo::UserAgent;
use Time::HiRes qw(time sleep);

my ($book, $out, $profile, $config, $prepare_only) = ('', '', '', '', 0);
GetOptions('book=s' => \$book, 'out=s' => \$out, 'profile=s' => \$profile,
    'config=s' => \$config, 'prepare-only' => \$prepare_only)
    or die "Invalid options\n";
die "Usage: $0 --book FILE --out NEW_DIRECTORY [--prepare-only | --profile oda|winlocal [--config FILE]]\n"
    unless $book && $out && ($prepare_only || $profile =~ /\A(?:oda|winlocal)\z/);

sub read_file {
    my ($path) = @_;
    open my $file, '<:raw', $path or die "Cannot read $path: $!\n";
    local $/;
    return <$file> // '';
}

sub write_file {
    my ($path, $text) = @_;
    open my $file, '>:raw', $path or die "Cannot write $path: $!\n";
    print {$file} $text;
    close $file or die "Cannot close $path: $!\n";
}

sub lf {
    my ($text) = @_;
    $text =~ s/\r\n?/\n/g;
    return $text;
}

my $original = read_file($book);
my $source = lf($original);
die "Expected the 1991 First Edition companion listing\n"
    unless $source =~ /From "SAS System for Statistical Graphics, First Edition"/
        && $source =~ /Michael Friendly/;

my ($documentation, $macros, $data) = $source =~
    /\A(.*?)(^%macro BIPLOT\(.*?)(^\/\* The AUTO Data Set:.*)\z/ms;
die "Cannot locate the original documentation, macros and data\n" unless $data;
my @datasets;
while ($data =~ m{^/\* The (\w+) Data Set:.*?(?=^/\* The \w+ Data Set:|\z)}msg) {
    my ($label, $code) = (lc($1), $&);
    my ($member) = $code =~ /^\s*data\s+(\w+)\s*;/mi;
    my ($cards) = $code =~ /^\s*(?:cards|datalines)\s*;[ \t]*\n(.*?)^[ \t]*;[ \t]*$/msi;
    die "Missing SAS data step or cards for $label\n" unless $member && defined($cards);
    push @datasets, {id => "data_$label", member => lc($member), code => $code};
}
die "Expected 14 inline datasets, found " . scalar(@datasets) . "\n" unless @datasets == 14;

my @definitions;
my @stack;
my %occurrences;
for my $line (split /\n/, $macros) {
    if ($line =~ /^[ \t]*%macro\s+(\w+)\s*\(/i) {
        my $name = lc($1);
        my $index = ++$occurrences{$name};
        my $case = $name =~ /^(?:corresp|lowess|partial|twoway)$/ ? "${name}_v" . (4+$index)
            : $name eq 'gensym' ? $index == 1 ? 'gensym_contour' : 'gensym_scatmat'
            : $name;
        my $alias = $case eq $name ? $name : "book_$case";
        my $definition = {id => $case, member => $name, alias => $alias, code => ''};
        push @definitions, $definition;
        push @stack, $definition;
    }
    if (@stack) {
        $_->{code} .= "$line\n" for @stack;
        pop @stack if $line =~ /^[ \t]*%mend\b/i;
    }
}
die "Expected 25 balanced macro definitions, found " . scalar(@definitions) . "\n"
    unless !@stack && @definitions == 25;
my %definitions = map { $_->{id} => $_ } @definitions;

my %calls;
my $cases_source = lf(read_file("$Bin/cases.sas"));
while ($cases_source =~ m{^/\* CASE (\w+) \*/\n(.*?)(?=^/\* CASE |\z)}msg) {
    $calls{$1} = $2;
}

# Execute the two literal plotting snippets from the documentation.
for my $pair (['biplot_example', 'biplot'], ['density_example', 'densplot']) {
    my ($id,$member) = @$pair;
    ($calls{$id}) = $documentation =~ /(^[ \t]+proc gplot data=\Q$member\E;\n.*?^[ \t]+symbol\w*[^;]*;)/msi;
    die "Cannot locate $id in the supplied file\n" unless $calls{$id};
}

my @cases;
my $program = "options notes noerrorabend nosyntaxcheck linesize=96 pagesize=54;\n"
    . lf(read_file("$Bin/fixtures.sas"));
my %row_counts = (auto=>74, baseball=>322, citytemp=>64, crime=>50, diabetes=>145,
    draftusa=>366, duncan=>45, fuel=>48, iris=>150, nations=>105, salary=>46,
    schools=>51, teeth=>32, wheat=>30);
my %plot_cases = map { $_ => 1 } qw(boxaxis boxanno boxplot contour gensym_contour dotplot
    lowess_v5 lowess_v6 nqplot partial_v5 partial_v6 scatmat gensym_scatmat stars symplot
    twoway_v5 twoway_v6 biplot_example density_example);

sub add_case {
    my ($case, $kind, $original_source, $code) = @_;
    push @cases, { id => $case, kind => $kind, expects_plot => $plot_cases{$case} ? JSON::PP::true : JSON::PP::false,
        source_sha256 => sha256_hex($original_source) };
    $program .= qq(\n%put MCP4SAS_GRAPHICS_BEGIN=$case;\n%let syscc=0;\noptions notes;\n);
    $program .= qq(ods text="MCP4SAS_GRAPHICS_CASE=$case";\n)
        . "title; footnote; goptions reset=all device=svg;\n" unless $kind eq 'dataset';
    $program .= "$code\nrun;\nquit;\n";
    $program .= "%put MCP4SAS_GRAPHICS_END=$case;\n";
}

for my $entry (@datasets) {
    my ($id,$member,$code) = @{$entry}{qw(id member code)};
    my $count = $row_counts{$member} // die "Unexpected data set $member\n";
    my $source_digest_input = $code;
    $code =~ s/^(Title 'Salary survey data';)/ *\/\n$1/mi if $member eq 'salary';
    add_case($id,'dataset',$source_digest_input,"$code\nrun;\n%book_rows($member,$count);");
}
for my $entry (@definitions) {
    my ($id, $member, $alias, $code) = @{$entry}{qw(id member alias code)};
    next if $id eq 'tdef';  # Defined and called inside SCATMAT.
    if ($alias ne $member) {
        $code =~ s/^(\s*%macro\s+)\Q$member\E\b/$1$alias/mi;
        $code =~ s/^(\s*%mend\s+)\Q$member\E\b/$1$alias/mi;
    }
    $code =~ s/%gensym\(/%book_gensym_contour(/gi if $id eq 'contour';
    $code =~ s/%gensym\(/%book_gensym_scatmat(/gi if $id eq 'scatmat';
    # CMS shell commands only applied to the retired SAS 5.18 runtime.
    $code =~ s/^[ \t]*%if &sysver < 6 & "&sysscp"="CMS".*?^[ \t]*%end;[^\n]*\n//ms if $id eq 'makefmt';
    $code =~ s/^([ \t]*if )name=("[^"]+")/$1upcase(name)=upcase($2)/gmi if $id eq 'boxplot';
    $code =~ s/^[ \t]*print city;/  print &id;/mi if $id eq 'stars';
    if ($id eq 'partial_v5') {
        # The older axis routines took data vectors. Reuse the companion
        # listing's viewport/range implementation with the original signature.
        my ($axes) = $definitions{partial_v6}{code} =~ /(^start axes\b.*?^finish;)/msi;
        die "Cannot locate the Version 6 axis module\n" unless defined $axes;
        $axes =~ s/^start axes[^\n]+/start axes (xa, ya, origin, len, labels);/i;
        $code =~ s/^start axes\b.*?^finish;/$axes/msi or die "Cannot update the Version 5 axis module\n";
    }
    $program .= "$code\n";
}
for my $id (map({ $_->{id} } @definitions), 'biplot_example', 'density_example') {
    my $code = $calls{$id} // die "Missing test invocation for $id\n";
    my $entry = $definitions{$id};
    if ($entry) {
        my $alias = $entry->{alias};
        $code = "%if not %sysmacexist($alias) %then %do; %put ERROR: $alias did not compile.; %end;\n$code";
    }
    add_case($id, $entry ? 'macro' : 'plotting_example', $entry ? $entry->{code} : $code, $code);
}
$program .= "\n%put MCP4SAS_GRAPHICS_COMPLETE;\n";

mkdir $out or die "Output directory must be new: $out: $!\n";
$out = abs_path($out);
my $json = JSON::PP->new->pretty->canonical;
my $manifest = {
    input_sha256 => sha256_hex($original), program_sha256 => sha256_hex($program),
    profile => $profile, cases => \@cases,
};
write_file("$out/book.sas",$program);
write_file("$out/manifest.json",$json->encode($manifest));
$| = 1;
print "Prepared ", scalar(@cases), " checked cases at $out\n";
exit 0 if $prepare_only;

my $repo = abs_path("$Bin/../..");
$config = abs_path($config) // die "Cannot find SASPy config\n" if $config;
my $listener = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1) or die $!;
my $port = $listener->sockport;
close $listener;
my $pid = fork();
die "Cannot fork MCP4SAS server: $!\n" unless defined $pid;
if (!$pid) {
    chdir $out or die $!;
    delete $ENV{SAS_LOCAL_HOME_DIR};
    $ENV{OPEN_RESULT} = '0';
    $ENV{SAS_ODA_AUTOLOAD_MACROS} = '0';
    $ENV{SAS_ODA_MACRO_LOADING} = 'none';
    open STDOUT, '>', 'server.log' or die $!;
    open STDERR, '>&', \*STDOUT or die $!;
    exec $^X, "$repo/server.pl", 'daemon', '-m', 'production', '-l', "http://127.0.0.1:$port";
    die "Cannot launch MCP4SAS server: $!\n";
}
my $owner = $$;
END {
    if (defined($owner) && $$ == $owner) {
        local $?;
        kill 'TERM', $pid;
        waitpid $pid, 0;
    }
}

my $ua = Mojo::UserAgent->new->connect_timeout(3)->request_timeout(30);
my $request_id = 0;
sub rpc {
    my ($method, $params) = @_;
    my $http = $ua->post("http://127.0.0.1:$port/mcp" => json => {
        jsonrpc => '2.0', id => ++$request_id, method => $method, params => $params,
    })->result;
    die "MCP HTTP error " . ($http->code // 'unknown') . "\n" unless $http->is_success;
    my $reply = $http->json;
    die "MCP did not return a result\n" unless ref($reply) eq 'HASH' && $reply->{result};
    return $reply->{result};
}

my $catalog;
for (1..40) {
    $catalog = eval { rpc('tools/list', {}) };
    last if $catalog;
    sleep .25;
}
my $tool = 'run_sas_codes_or_files_in_ODA';
die "MCP SAS tool unavailable; see $out/server.log\n" unless $catalog
    && grep { $_->{name} eq $tool } @{$catalog->{tools}};
my $report_file = "$out/mcp.log";
my %arguments = (sas_codes_or_file => "$out/book.sas", saspy_cfgname => $profile,
    wait_seconds => 0, max_log_chars => 0, run_timeout_seconds => 420, persistent => 'false',
    output_file => $report_file);
$arguments{saspy_cfgfile} = $config if $config;
$arguments{oda_macro_loading} = 'none' if $profile eq 'oda';
my $started = time;
my $response = rpc('tools/call', {name => $tool, arguments => \%arguments});
my $state = $response->{structuredContent} // {};
while (($state->{status} // '') eq 'RUNNING' && time - $started <= 450) {
    sleep 2;
    $response = rpc('tools/call', {name => $tool,
        arguments => {pid => $state->{pid}, wait_seconds => 5, max_log_chars => 0}});
    $state = $response->{structuredContent} // {};
}
write_file("$out/mcp.json",$json->encode($response));

my $report = -f $report_file ? read_file($report_file) : '';
my ($runtime) = $report =~ /^=== SAS Log ===\r?\n(.*?)(?:^=== Output ===|\z)/ms;
my %case_by_id = map { $_->{id} => $_ } @cases;
my $results_dir = $state->{results_directory}
    ? File::Spec->rel2abs($state->{results_directory}, $out) : undef;
my @html_files;
if ($results_dir && opendir(my $dir, $results_dir)) {
    @html_files = map { "$results_dir/$_" } sort grep { /^sas_res_\w+\.html$/ } readdir $dir;
    closedir $dir;
}
for my $file (@html_files) {
    my $current;
    my $html = read_file($file);
    while ($html =~ /MCP4SAS_GRAPHICS_CASE=(\w+)|(<svg\b[^>]*>.*?<\/svg>)/gsi) {
        if (defined $1) {
            $current = $case_by_id{$1};
        } elsif ($current && $2 =~ /<(?:path|polyline|polygon|line|circle|rect|text)\b/i) {
            ++$current->{svg_figures};
        }
    }
}
my @outside;
my $active;
for my $line (split /\r?\n/,$runtime // '') {
    if ($line =~ /^MCP4SAS_GRAPHICS_BEGIN=(\w+)\s*$/) {
        $active = $case_by_id{$1};
    } elsif ($line =~ /^MCP4SAS_GRAPHICS_END=(\w+)\s*$/) {
        ++$active->{completions} if $active && $active->{id} eq $1;
        undef $active;
    } elsif ($line =~ /^MCP4SAS_GRAPHICS_ROWS=(\w+)\s+(\d+)\s*$/ && $active) {
        $active->{rows}{$1} = 0 + $2;
    } elsif ($line =~ /^(?:ERROR\b|WARNING: Apparent (?:invocation|symbolic reference)|NOTE: (?:Invalid data|Variable .+ is uninitialized))/i) {
        if ($active) {push @{$active->{errors}}, $line}
        else {push @outside, $line}
    } elsif ($active && $line =~ /^WARNING:/) {
        push @{$active->{warnings}}, $line;
    }
}
for my $case (@cases) {
    if ($case->{expects_plot} && !$case->{svg_figures}) {
        push @{$case->{errors}}, 'SAS HTML has no SVG figure for this case';
    }
    $case->{status} = ($case->{completions} // 0) != 1 ? 'unverified'
        : @{$case->{errors} // []} ? 'failed' : 'passed';
}
my $passed = grep { $_->{status} eq 'passed' } @cases;
$manifest->{outside_case_errors} = \@outside;
$manifest->{terminal_status} = $state->{status} // 'unknown';
$manifest->{html_files} = \@html_files;
$manifest->{complete} = ($runtime // '') =~ /^MCP4SAS_GRAPHICS_COMPLETE\s*$/m ? JSON::PP::true : JSON::PP::false;
$manifest->{seconds} = 0 + sprintf('%.2f',time-$started);
write_file("$out/results.json",$json->encode($manifest));
print "$profile: $passed/", scalar(@cases), " passed ($manifest->{terminal_status}). Results: $out/results.json\n";
exit($passed == @cases && $manifest->{terminal_status} eq 'COMPLETE' && $manifest->{complete} && !@outside ? 0 : 1);
