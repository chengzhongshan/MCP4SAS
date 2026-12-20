use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../MCPDeps";
use SAS_Source_Analysis;
use Test::More;
{
    my $code = ("/* comment */\r\n" x 600) . "%macro x;\n%local ok;\n%mend;\n%if: %return;\n";
    my $plain = SAS_Source_Analysis::analyze_source($code);
    my $count = 0;
    my $scan = \&SAS_Source_Analysis::analyze_inline_data;
    no warnings 'redefine';
    local *SAS_Source_Analysis::analyze_inline_data = sub { ++$count if length($_[0]) >= 8192; $scan->(@_) };
    {
        local $SAS_Source_Analysis::scan_cache = {};
        is(SAS_Source_Analysis::mask_noncode($code),$plain->{masked},'cached mask preserves CRLF offsets');
        SAS_Source_Analysis::mask_comments('/* short fragment */');
        SAS_Source_Analysis::macro_dependency_view($code);
        SAS_Source_Analysis::include_targets($code);
        my $issues = SAS_Source_Analysis::open_code_macro_issues($code);
        is_deeply([map { $_->{line} } @$issues],[604],'line number after a macro definition and label');
        is($count,1,'all consumers share one scan of the large program');
        my $edited = $code;
        substr($edited,-2,1,"'");
        is(SAS_Source_Analysis::analyze_source($edited)->{findings}[0]{type},'unclosed_single_quote',
            'same-length edit invalidates the cached scan');
        is($count,2,'edited source was scanned');
        utf8::upgrade($edited);
        SAS_Source_Analysis::mask_comments($edited);
        is($count,3,'decoded text is distinct from raw bytes');
    }
    SAS_Source_Analysis::mask_comments($code);
    SAS_Source_Analysis::mask_comments($code);
    is($count,5,'no cache survives outside the submission');
}
for my $entry(qw(run_sas_codes_or_files_in_ODA.pl run_sas_codes_or_script_in_ODA.pl)) {
    open my $fh,'<',"$FindBin::Bin/../$entry" or die $!;
    my $source=do {local $/;<$fh>};
    for my $name(qw(_blank_preserving_newlines sanitize_sas_text_for_macro_lint _count_newlines scan_sas_text_for_macro_invocation_spans)) {
        my ($function)=$source =~ /^(sub \Q$name\E \{.*?^\})/ms;
        die "Missing $name" unless $function;
        no warnings 'redefine';eval $function;die $@ if $@;
    }
    my $spans=scan_sas_text_for_macro_invocation_spans('%outer(%inner(a), b);');
    is_deeply([map {[$_->{name},$_->{start_line},$_->{end_line},$_->{closed}]} @$spans], [['inner',1,1,1],['outer',1,1,1]], "$entry nested invocations retain closing order");
    is_deeply(scan_sas_text_for_macro_invocation_spans(q{'%ignored('; /* %comment( */}), [], "$entry inert invocations remain masked");
    $spans=scan_sas_text_for_macro_invocation_spans("%space \n\t (x)");
    is_deeply([map {[$_->{name},$_->{start_line},$_->{end_line},$_->{closed}]} @$spans],[['space',1,2,1]], "$entry multiline call retains line numbers");
    $spans=scan_sas_text_for_macro_invocation_spans(('x = 1;' . "\n") x 30000 . "%open(\nvalue");
    is(scalar @$spans,1,"$entry scans a large preamble without losing the final call");
    is($spans->[0]{start_line},30001,"$entry large-source diagnostic line is correct");
    ok(!$spans->[0]{closed},"$entry still detects missing closing parentheses");
}
done_testing;
