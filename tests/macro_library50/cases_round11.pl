use strict;
use warnings;
use File::Basename qw(dirname);
use lib dirname(__FILE__);
use SAS_Macro_Cases;
use SAS_Sample_Cases qw(table collect lit);
use List::Util qw(sum min max);

# Only calls and synthetic inputs. The user's own macros are loaded by SAS autocall.
my ($cases, $record) = SAS_Macro_Cases::catalog(4101);
my ($in, $out) = ('@id@_in', '@id@_out');

sub scenarios {
    my ($macro, $create, @helpers) = @_;
    for my $v (1..5) {
        for my $shape (0..3) {
            my ($title, $program, $expected) = $create->($shape, $v);
            die "Invalid example for $macro" unless length($expected) && length($expected) < 1000
                && $program =~ /%\Q$macro\E\(/i;
            $record->($macro, "$title (input $v)", $program, "$expected", helpers => [@helpers]);
        }
    }
}

sub scalar_sql {
    return "proc sql noprint; select $_[0]; quit;\n";
}

sub columns {
    my ($table) = @_;
    return scalar_sql("upcase(name) into :mcp_observed separated by '~' from dictionary.columns "
        . "where libname='WORK' and memname=upcase('$table') order by varnum");
}

# Construct moments from known beta shapes and check both recovered parameters.
scenarios('estimate_alpha_beta', sub {
    my ($s,$v) = @_;
    my ($a,$b) = @{([$v,$v],[$v,11],[13,$v],[$v/2,7.5])[$s]};
    my $mu = $a / ($a+$b);
    my $var = $a*$b / (($a+$b)**2 * ($a+$b+1));
    my $code = "data _null_; mu=$mu; variance=$var; %estimate_alpha_beta(mu=mu,var=variance);\n"
        . "call symputx('mcp_observed',catx(':',round(alpha*1000),round(beta*1000)),'G'); run;";
    return ("Recover beta shapes $a and $b", $code, ($a*1000).':'.($b*1000));
});

scenarios('range2consecutive_num', sub {
    my ($s,$v) = @_;
    my $hi = $v+7;
    my ($arg,$step,$extra,@want);
    if ($s==0) { ($arg,$step,@want) = ("$v-$hi",2,map {$v+2*$_} 0..3); }
    if ($s==1) { ($arg,$step,@want) = ("$v $hi-$hi 22",1,$v,$hi,22); }
    if ($s==2) { ($arg,$step,@want) = ("$v-$hi 15-20 26-30",'3 2',$v,$v+3,$v+6,15,17,19,26,28,30); }
    if ($s==3) {
        ($arg,$step,@want) = ("$v..$hi 19",4,$v,$v+4,19);
        $extra = ',linker4consecutivenum=%str(\.\.)';
    }
    return ("Expand $arg in steps of $step",
        "%let mcp_observed=%range2consecutive_num($arg,step=$step".($extra//'').");",join(' ',@want));
}, 'ntokens');

scenarios('mk_dbquote_varlist', sub {
    my ($s,$v) = @_;
    my ($sep,$join) = @{([':', '|'], [';', ':'], ['_', '+'], ['-', '~'])[$s]};
    my @terms = map {"g$v".chr(96+$_)} 1..($v+1);
    my $list = join($sep,@terms);
    my ($arg,$pattern) = $s==1 ? ("%str($list)",'%str(;)') : ($list,$sep);
    return ("Uppercase and quote $list with $join",
        "%let mcp_observed=%mk_dbquote_varlist($arg,$pattern,%str($join));",
        join($join,map {lit(uc $_)} @terms));
});

scenarios('opends', sub {
    my ($s,$v) = @_;
    my $rows = $s==0 ? 0 : $v*($s+1);
    my $width = 2+$v;
    my $src = "data $in; length key \$$width x1-x$v 8; key='A'; call missing(of x1-x$v); do x1=1 to $rows; output; end; stop; run;\n";
    my $ds = ($in,"work.$in","Work.$in","WORK.$in")[$s];
    my $attr = (qw(NLOBS NVARS NOBS NVARS))[$s];
    my $value = $s%2 ? $v+1 : $rows;
    return ("Open the table and read $attr plus key length",
        $src . "%global dsid; %let dsid=0; %opends($ds);\n"
        . '%let mcp_observed=%sysfunc(attrn(&dsid,'.$attr.')):%sysfunc(varlen(&dsid,1)):%sysfunc(close(&dsid));',
        "$value:$width:0");
});

scenarios('checkvarname', sub {
    my ($s,$v) = @_;
    my $name = ("_v$v"."_N",$v."bad","a-$v"."_c","x$v".('z' x 30))[$s];
    return ("Check V7 name $name",'%global valid; %let valid=unset; '."%checkvarname($name);".' %let mcp_observed=&valid;',
        $s==0 || $s==3 ? '1':'0');
});

for my $partial (0,1) {
    my $macro = $partial ? 'Rename_Add_Prefix4Most_Vars' : 'Rename_Add_Prefix4All_Vars';
    scenarios($macro, sub {
        my ($s,$v) = @_;
        my $prefix = ('new_', '_', "v$v", 'derived_')[$s];
        my @names = ('key', 'grp', map {"raw_$_"} 1..$v);
        my @keep = !$partial ? () : $s==1 ? ('key','grp') : $s==2 ? ('grp') : ('key');
        my $regex = $partial && $s==3;
        my $args = ($s%2 ? "work.$in" : $in).",$prefix";
        $args .= ','.join(' ',@keep) if $partial;
        $args .= ',replace_rgx_in_varname=^raw_' if $regex;
        my $code = table('in',"length @names 8;",join('; ',map {"$_=1"} @names)) . "%$macro($args); quit;\n" . columns($in);
        my @want;
        for my $col (@names) {
            my $name = $col;
            $name =~ s/^raw_// if $regex;
            push @want, uc((grep {$_ eq $col} @keep) ? $col : $prefix.$name);
        }
        return ("Inspect column order with prefix $prefix and exclusions [@keep]", $code, join('~',@want));
    });
}

scenarios('rename_sas_dsd', sub {
    my ($s,$v) = @_;
    my $from = $s%2 ? "work.$in" : $in;
    my $to = ($out, $out, "work.$out", "work.$in")[$s];
    my $code = table('in','',map {"key=$_; val=".($_*$v)} 1..$v);
    $code .= "%rename_sas_dsd($from,$to); quit;\n"
        . scalar_sql("cats(count(*),':',sum(val),':',%sysfunc(exist($in))) into :mcp_observed trimmed from $to");
    return ("Rename WORK table using form $s and verify ownership", $code,
        join(':',$v,$v*$v*($v+1)/2,$s==3 ? 1 : 0));
});

scenarios('dsd_x_multiple_dsd_y', sub {
    my ($s,$v) = @_;
    my @left = @{([$v],[-$v,0,$v],[1,1,$v+2],[reverse 1..$v])[$s]};
    my @right = map {10+$_} 1..($s+1);
    my $code = table('in','', map {"k=$_"} @left) . table('rhs','',map {"k=$_"} @right);
    $code .= "%dsd_x_multiple_dsd_y($in,x_,\@id\@_rhs,$out); quit;\n" . collect('out',"catx(':',x_k,k)",'k,x_k');
    my @want;
    for my $r (@right) { push @want, map {"$_:$r"} sort {$a<=>$b} @left; }
    return ("Cross product with shared column names, shape $s", $code, join('~',@want));
}, 'Rename_Add_Prefix4All_Vars');

scenarios('SplitDsdIntoMultiDsdsByNumGrp', sub {
    my ($s,$v) = @_;
    my @groups = @{([$v],[2,7+$v],[0,1,2+$v],[10,20,30,40+$v])[$s]};
    my (@data,@want,@parts);
    for my $i (1..@groups) {
        my $g = $groups[$i-1];
        push @data, map {"k=$g; z=$_"} 1..$v;
        push @want, map {"$i:$g:$_"} 1..$v;
        push @parts, "select $i as part, grp".$i."k as k, grp".$i."z as z from $out$i";
    }
    my $check = join(' union all ',@parts);
    my $code = table('in','', reverse @data) . "%SplitDsdIntoMultiDsdsByNumGrp($in,k,$out); quit;\n"
        . scalar_sql("catx(':',part,k,z) into :mcp_observed separated by '~' from ($check) order by part,z");
    return ("Split and reconstruct groups @groups", $code, join('~',@want));
}, 'Rename_Add_Prefix4All_Vars');

scenarios('split_wide_dsd', sub {
    my ($s,$v) = @_;
    my $width = $v+3;
    my $chunk = (1,2,$width-1,$width+2)[$s];
    my @cols = map {'x'.(20-$_)} 1..$width;
    my $code = table('in',"length @cols 8;",join('; ',map {"$_=1"} @cols))
        . "%split_wide_dsd($in,$out,$chunk,\@id\@_members,delete_original_dsd=0); quit;\n";
    my @expect;
    my @select;
    for (my $i=1; $i<=$width; $i+=$chunk) {
        push @select, "select $i as part,varnum,name from dictionary.columns where libname='WORK' and memname=upcase('$out$i')";
        push @expect, map {"$i:".uc($_)} @cols[$i-1..min($i+$chunk-2,$#cols)];
    }
    my $parts = join(' union all ',@select);
    $code .= scalar_sql("catx(':',part,upcase(name)) into :mcp_observed separated by '~' from ($parts) order by part,varnum");
    return ("Preserve original order cutting $width columns every $chunk", $code, join('~',@expect));
});

scenarios('filter_longform_dsd4matrix', sub {
    my ($s,$v) = @_;
    my ($fun,$op) = @{(['min','<'],['max','>'],['mean','>='],['sum','<='])[$s]};
    my $cut = (4,8,6,16)[$s];
    my (@data,@grid);
    for my $r (1..4) {
        for my $c (1..4) {
            my $z = ($r*$r + $v*$c + $r*$c) % 12;
            push @data,"r=$r; c=$c; z=$z";
            push @grid,[$r,$c,$z];
        }
    }
    for my $axis (1,0) {
        my %values;
        push @{$values{$_->[$axis]}}, $_->[2] for @grid;
        my %keep;
        for my $k (keys %values) {
            my @z = @{$values{$k}};
            $keep{$k} = (min(@z)<$cut, max(@z)>$cut, sum(@z)/@z>=$cut, sum(@z)<=$cut)[$s];
        }
        @grid = grep {$keep{$_->[$axis]}} @grid;
    }
    my $code = table('in','',@data)
        . "%filter_longform_dsd4matrix(dsdin=$in,var4matrix_row=r,var4matrix_col=c,value_var4matrix=z,"
        . "value_cutoff_fun=$fun,value_cutoff=$cut,cutoff_condition=$op,dsdout=$out); quit;\n"
        . "%let mcp_observed=EMPTY;\n" . collect('out',"catx(':',r,c,z)",'r,c');
    return ("Retain columns then rows by $fun $op $cut", $code,
        @grid ? join('~',map {join(':',@$_)} @grid) : 'EMPTY');
});

scenarios('sparse_mut_tb2full_long_tb', sub {
    my ($s,$v) = @_;
    my $n = $v+2;
    my @groups = 1..($s+1);
    my (@entries,@want);
    for my $g (@groups) {
        for my $k (1..$n) {
            my $present = (($k+$g)%3==0 || $k==$g);
            my $tag = ($present && !($s==2 && $k==$g)) ? 'hit' : '';
            push @entries, "k=$k; grp=$g; tag='$tag'" if $present;
            push @want, join(':',$g,$k,$tag ? 1:0);
        }
        push @entries, "k=99; grp=$g; tag='external'" if $s==3;
    }
    my $code = table('in','length tag $10;',@entries) . table('base','',map {"sid=$_"} 1..$n);
    $code .= "%sparse_mut_tb2full_long_tb(sparse_mut_tb=$in,mut_var=tag,sample_var=k,grp_var4mut=grp,"
        . "sample_info_full_tb=\@id\@_base,fsample_var=sid,newvar4mut_occurrence=present,outdsd=$out); quit;\n"
        . collect('out',"catx(':',grp,sid,present)",'grp,sid');
    return ("Complete sparse grid for $n members across ".scalar(@groups)." groups", $code,join('~',@want));
});

scenarios('transpose_rows2cols4table', sub {
    my ($s,$v) = @_;
    my $n = $v+1;
    my $prefix = ('key','row label ','long name '.('x' x 34),'item-')[$s];
    my @labels = map {$prefix.$_} 1..$n;
    my $code = table('in','length tag $60;',map {"tag='$labels[$_-1]'; cost=".($_*3)."; delta=".(-$_)} reverse 1..$n)
        . "%transpose_rows2cols4table(data=$in,out=$out,by=tag,var=delta cost,mapout=\@id\@_map); quit;\n";
    my @cols = map { sprintf 'COL%07d',$_ } 1..$n;
    $code .= collect('out',"catx(':',upcase(Rowlabels),".join(',',@cols).")",'Rowlabels');
    $code .= "%let mcp_values=&mcp_observed;\n"
        . collect('map',"catx(':',_idname,_longby)",'_idname')
        . '%let mcp_observed=&mcp_values~&mcp_observed;';
    my @want = (join(':','COST',map {3*$_} 1..$n),join(':','DELTA',map {-$_} 1..$n));
    push @want, map {"$cols[$_]:$labels[$_]"} 0..$#cols;
    return ("Check transposed cells and long label lookup, shape $s", $code, join('~',@want));
});

scenarios('square_boxes', sub {
    my ($s,$v) = @_;
    my $x = $v-3;
    my $width = (1,0.5,2,0.25)[$s];
    my ($lo,$hi) = @{([-$v,$v],[$v,-$v],[$v,$v],[$v,$v+$width])[$s]};
    my $half = abs($hi-$lo)*$width/2;
    my $mid = ($hi+$lo)/2;
    my @want = map {join(':',($x+$_->[0]*$half)*100,($mid+$_->[1]*$half)*100)}
        ([-1,-1],[1,-1],[1,1],[-1,1],[-1,-1]);
    my $code = table('in','',"x=$x; y1=$lo".($s==3?'':"; y2=$hi"))
        . "%square_boxes(inputdsd=$in,width=$width,outdsd=$out,plot_it=0);\n"
        . collect('out',"catx(':',_x_*100,_y_*100)",'order');
    return ("Verify closed square at x=$x and height endpoints $lo,$hi", $code,join('~',@want));
}, 'varexist');

scenarios('regression_estimator', sub {
    my ($s,$v) = @_;
    my $slope = ($v,-$v,$v/2,0)[$s];
    my $base = $v+7;
    # Symmetric residuals (1,-2,1) have zero mean and zero product with x.
    my @data = map {"x=$_; y=".($base+$slope*$_+($_==0?-2:1))} -1..1;
    push @data,'x=8; y=.' if $s==3;
    my $code = table('in','',@data)."%regression_estimator(dsdin=$in,xvar=x,yvar=y,outdsd=$out); quit;\n"
        . collect('out',"catx(':',upcase(variable),round(estimate*100))",'variable');
    return ("Recover slope $slope and intercept $base", $code,'INTERCEPT:'.($base*100).'~X:'.($slope*100));
});

scenarios('regress_out_covar_effects', sub {
    my ($s,$v) = @_;
    my (@data,@want);
    my $i = 0;
    for my $g (1..2+$s) {
        my @offset = $s==1 && $g==1 ? (0) : (-$v,0,$v);
        for my $d (@offset) {
            ++$i;
            push @data, "k=$i; site=$g; y=".($g*10+$d);
            push @want,$d;
        }
    }
    my $code = table('in','',reverse @data)
        . "%regress_out_covar_effects(dsdin=$in,dsdout=$out,varadjlist=site,modeladjlist=site,signal_var=y,adjsignal_var=adj); quit;\n"
        . collect('out','round(adj,0.00001)','k');
    return ("Remove group means for ".(2+$s)." sites", $code, join('~',@want));
});

scenarios('quantile4dsd', sub {
    my ($s,$v) = @_;
    my @z = map { $s==1 ? int($_/3) : $s==2 ? -$_ : $s==3 ? $v : $_*$v } 1..(9+$v);
    my @sorted = sort {$a<=>$b} @z;
    # SAS percentile definition 5 averages adjacent order statistics at integer ranks.
    my @q;
    for my $p (2..9) {
        my $t = $p*@z;
        my $i = int($t/10);
        push @q, $t%10 ? $sorted[$i] : ($sorted[$i-1]+$sorted[$i])/2;
    }
    my @want = map {my $x=$_; 1+grep {$x>$_} @q} @z;
    my @data = map {"k=$_; z=$z[$_-1]"} 1..@z;
    if ($s==2) {push @data,'k=99; z=.'; push @want,'.';}
    my $code = table('in','',@data)."%quantile4dsd($in,z,band);\n".collect('in','band','k');
    return ("Classify percentiles with ".scalar(@z)." values and tie pattern $s", $code,join('~',@want));
});

scenarios('random_subset_cols4dsd', sub {
    my ($s,$v) = @_;
    my $n = 4+$v;
    my $p = (1,0.5,0.25,0.75)[$s];
    my $code = table('in','', 'key=1; label=12; other=5; '.join('; ',map {"c$_=$_"} 1..$n))
        . "%random_subset_cols4dsd($in,^c,^key|^label,$p,$out);\n"
        . scalar_sql("catx(':',sum(lowcase(name) in ('key','label')),sum(lowcase(name) like 'c%'),count(*)) "
            . "into :mcp_observed trimmed from dictionary.columns where libname='WORK' and memname=upcase('$out')");
    my $k = int($p*$n);
    return ("Keep two fixed columns and sample $p of $n candidates", $code,"2:$k:".($k+2));
});

scenarios('groupsummary', sub {
    my ($s,$v) = @_;
    my $fn = (qw(sum mean min max))[$s];
    my (@data,@want);
    for my $g (1..$v+1) {
        my @z = ($v-$g,2*$v,$g+$v);
        push @data,map {"key=$g; z=$_"} @z;
        my $value = (sum(@z),sum(@z)/3,min(@z),max(@z))[$s];
        push @want, "$g:".int($value*100+0.5*($value<0?-1:1));
    }
    my $code = table('in','',reverse @data)
        . "%groupsummary($in,key,z,$fn,$out,include_org_dsd_in_output=0);\n"
        . collect('out',"catx(':',key,round(z_$fn*100))",'key');
    return ("Summarize $fn by key", $code,join('~',@want));
});

for my $numbered (0,1) {
    my $macro = $numbered ? 'makebinnum' : 'makebins';
    scenarios($macro, sub {
        my ($s,$v) = @_;
        my $range = 2*$v+1;
        my $step = (1,2,4,0.5)[$s];
        my $start = $numbered ? 0 : -$range;
        my $span = $range-$start;
        my $last = int($span/$step);
        ++$last if $step*$last < $span;
        my $fmt = 'fmt@id@z';
        my $code = "%$macro($range,$step,$fmt);\n"
            . scalar_sql("catx(':',round(binstart*10),round(binend*10),".($numbered ? 'label' : 'type')
                . ") into :mcp_observed separated by '~' from for$fmt order by binstart");
        my @want = map {join(':',10*($start+$_*$step),10*($start+($_+1)*$step),$numbered ? $_+1:'n')} 0..$last;
        return ("Check format control rows for range $range step $step",$code,join('~',@want));
    });
}

for my $split (1,0) {
    my $macro = $split ? 'geno2allelecolumns' : 'allele_columns2geno';
    scenarios($macro, sub {
        my ($s,$v) = @_;
        my $width = $s+1;
        my (@data,@want,@cols);
        my @pairs = qw(00 01 10 11);
        for my $i (1..$width) {
            push @cols, $split ? ("g".$i."_A1","g".$i."_A2") : "Geno4a".$i."_b".$i;
        }
        for my $r (1..$v) {
            my @row = ("k=$r");
            my @outrow = ($r);
            for my $i (1..$width) {
                my $pair = $pairs[($r+$i+$s)%4];
                my ($a,$b) = split //,$pair;
                if ($split) {push @row,"g$i='$pair'"; push @outrow,$a,$b;}
                else {push @row,"a$i=$a","b$i=$b"; push @outrow,join('',sort ($a,$b));}
            }
            push @data,join('; ',@row);
            push @want,join(':',@outrow);
        }
        my $hi = 1+$width*($split ? 1 : 2);
        my $arg = $split ? 'cols4genos' : 'cols4alleles';
        my $code = table('in','',@data)
            . "%$macro(dsd=$in,$arg=".($hi==2?'2':"2-$hi").",outdsd=$out); quit;\n"
            . collect('out',"catx(':',k,".join(',',@cols).")",'k');
        return ("Preserve row keys across $width synthetic binary pairs", $code, join('~',@want));
    }, qw(pull_column check_col_orders get_consecutive_num4linker));
}

scenarios('randomize_var', sub {
    my ($s,$v) = @_;
    my $n = $v+4;
    my @z = map { ($_*3, $_%2, -$_, $_%3 ? $_ : '.')[$s] } 1..$n;
    my $code = table('in','',map {"k=$_; z=$z[$_-1]"} 1..$n)
        . "%randomize_var($in,z,integer,$out);\n"
        . collect('out',"catx(':',k,old_z)",'k')
        . "%let mcp_keys=&mcp_observed;\n".collect('out','z','z')
        . '%let mcp_observed=&mcp_keys~&mcp_observed;';
    # The permutation can vary. The original key-value association and multiset must survive.
    my @sorted = sort {($a eq '.' ? -1000 : $a) <=> ($b eq '.' ? -1000 : $b)} @z;
    my @want = map {"$_:$z[$_-1]"} 1..$n;
    return ("Check shuffled values, multiplicity and original key alignment shape $s", $code, join('~',@want,@sorted));
});

die 'Expected exactly 500 new library cases' unless @$cases == 500;
return $cases;
