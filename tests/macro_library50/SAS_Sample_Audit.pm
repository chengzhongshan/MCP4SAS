package SAS_Sample_Audit;

use strict;
use warnings;
use Digest::SHA qw(sha256_hex);

sub fingerprint {
    my ($source) = @_;
    $source =~ s/\r\n/\n/g;
    # Strip the common assertion wrapper and generated case identifier so a
    # different marker or table prefix cannot make the same setup look novel.
    if ($source =~ /\Aoptions mautolocdisplay[^\n]*\n%let mcp_observed=;\n(.*?)\nquit;\ndata _null_;\n[ \t]+length actual \$1000;/s) {
        $source = $1;
    }
    $source =~ s{/\*.*?\*/}{}gs;
    $source =~ s/ml\d{2,4}(?=[a-z_]|\b)/mlcase/gi;
    $source =~ s/[ \t\n]+/ /g;
    return sha256_hex(lc $source);
}

sub check_cases {
    my ($repo, $git_repo, $new, $old) = @_;
    my (%new_by_hash, %new_techniques, %prior_techniques);
    for my $case (@$new) {
        my $hash = fingerprint($case->{source});
        die "Equivalent SAS programs $new_by_hash{$hash} and $case->{id}\n" if exists $new_by_hash{$hash};
        $new_by_hash{$hash} = $case->{id};
        $new_techniques{$case->{technique}} = 1 if defined $case->{technique};
    }
    for my $catalog (@$old) {
        for my $case (@$catalog) {
            my $hash = fingerprint($case->{source});
            die "Historical catalog overlap $case->{id} and $new_by_hash{$hash}\n" if exists $new_by_hash{$hash};
            $prior_techniques{$case->{technique}} = 1 if defined $case->{technique};
        }
    }
    my @repeated = grep { exists $prior_techniques{$_} } sort keys %new_techniques;
    die "Repeated online sample techniques: @repeated\n" if @repeated;
    open my $git, '-|', 'git', '-C', $git_repo, 'ls-files', '-z', '--', ':(glob)**/*.sas'
        or die "Could not enumerate tracked SAS programs: $!\n";
    my @programs = do { local $/ = "\0"; <$git> };
    close $git or die "Could not enumerate tracked SAS programs\n";
    for my $path (@programs) {
        $path =~ s/\0\z//;
        open my $program, '<:raw', "$repo/$path" or die "Cannot read prior SAS program $path: $!\n";
        my $source = do { local $/; <$program> // '' };
        close $program;
        my $hash = fingerprint($source);
        die "Tracked program overlap $new_by_hash{$hash} and $path\n" if exists $new_by_hash{$hash};
    }
    return { prior_catalog_cases => scalar(map { @$_ } @$old), tracked_sas_programs => scalar @programs,
        normalized_matches => 0, distinct_current_programs => scalar keys %new_by_hash,
        prior_sample_techniques => scalar keys %prior_techniques,
        distinct_current_sample_techniques => scalar keys %new_techniques };
}

1;
