package SAS_ODA_Macro_Work;

use strict;
use warnings;
use File::Spec;
use SAS_Source_Analysis;

sub library_index {
    my ($root) = @_;
    opendir my $dir, $root or die "Cannot open macro library $root: $!\n";
    my %paths;
    for my $name (sort readdir $dir) {
        next unless $name =~ /^([a-z_][a-z0-9_]*)\.sas$/i;
        my $key = lc $1;
        my $path = File::Spec->catfile($root, $name);
        # Avoid a file metadata request for every unused macro on a shared drive.
        # Resolve case collisions now, and check other files only on demand.
        if (exists $paths{$key}) {
            next unless -f $path;
            die "Ambiguous autocall filename for $key in $root\n" if -f $paths{$key};
        }
        $paths{$key} = $path;
    }
    closedir $dir;
    return \%paths;
}

sub sources_for_cases {
    my ($library, $cases) = @_;
    my @pending = map { lc $_ } map { $_->{macro}, @{$_->{helpers} || []} } @$cases;
    my %sources;
    while (@pending) {
        my $macro = shift @pending;
        next if exists $sources{$macro};
        my $path = $library->{$macro};
        die "Missing required autocall source $macro.sas\n" unless defined $path && -f $path;
        open my $fh, '<:raw', $path or die "Cannot read $path: $!\n";
        my $text = do { local $/; <$fh> // '' };
        close $fh or die "Cannot close $path: $!\n";
        die "Empty autocall source $path\n" unless length $text;
        $sources{$macro} = $text;
        my $active = SAS_Source_Analysis::macro_dependency_view($text);
        for my $dependency ($active =~ /%([a-z_][a-z0-9_]*)/ig) {
            my $key = lc $dependency;
            push @pending, $key if exists($library->{$key}) && !SAS_Source_Analysis::is_builtin_macro_name($key);
        }
    }
    return \%sources;
}

# The files exist only under SAS WORK, which gives each remote connection its
# own lowercase Linux autocall library. Write bytes so SAS quoting in a macro
# file is never interpreted as part of the program creating the file.
sub prelude {
    my ($sources, $exports) = @_;
    my @lines;
    for my $name (sort keys %$sources) {
        push @lines, qq{filename mwsrc "%sysfunc(pathname(work))/$name.sas";},
            'data _null_;', '    file mwsrc recfm=n;';
        for my $bytes ($sources->{$name} =~ /(.{1,48})/sg) {
            push @lines, "    put '" . unpack('H*', $bytes) . "'x;";
        }
        push @lines, 'run;', 'filename mwsrc clear;';
    }
    push @lines, 'options insert=(sasautos="%sysfunc(pathname(work))") mautosource mrecall;',
        '%put MCP4SAS_AUTOCALL_WORK=%sysfunc(pathname(work));';
    if ($exports) {
        push @lines, '%let PIPELINE_SAS_HOME=%sysfunc(pathname(work));',
            'filename mwowner "%superq(PIPELINE_SAS_HOME)/mcp-library-owner.txt";',
            q{data _null_; file mwowner; put 'Owned by the MCP4SAS validation job'; run;},
            'filename mwowner clear;';
    }
    return join "\n", @lines, '';
}

sub export_assertion {
    return <<'SAS';
filename mwmat "%superq(PIPELINE_SAS_HOME)/matrix.tab";
filename mwrows "%superq(PIPELINE_SAS_HOME)/rowlabels.txt";
filename mwcols "%superq(PIPELINE_SAS_HOME)/collabels.txt";
data _null_;
    length row col1 col2 extra $32;
    valid=1;
    do until(matrix_end);
        infile mwmat dsd dlm='09'x truncover end=matrix_end eof=export_failed;
        input a b extra;
        matrix_count+1;
        if not missing(extra) or not ((matrix_count=1 and a=0 and b=-9) or
                                      (matrix_count=2 and a=-2 and b=5)) then valid=0;
    end;
    do until(rows_end);
        infile mwrows dsd dlm='09'x truncover end=rows_end eof=export_failed;
        input row extra;
        row_count+1;
        if not missing(extra) or not ((row_count=1 and row='r1') or
                                      (row_count=2 and row='r2')) then valid=0;
    end;
    do until(cols_end);
        infile mwcols dsd dlm='09'x truncover end=cols_end eof=export_failed;
        input col1 col2 extra;
        col_count+1;
        if upcase(col1) ne 'A' or upcase(col2) ne 'B' or not missing(extra) then valid=0;
    end;
    if valid and matrix_count=2 and row_count=2 and col_count=1 then
        put 'MCP4SAS_ODA_EXPORT_PASS=ML44';
    else link export_failed;
    stop;
    export_failed:
    put 'ERROR: MCP4SAS ODA matrix export does not match the expected files ' matrix_count= row_count= col_count= valid=;
    stop;
run;
filename mwmat clear;
filename mwrows clear;
filename mwcols clear;
SAS
}

1;
